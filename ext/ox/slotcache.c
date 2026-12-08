/* slotcache.c
 * Copyright (c) 2011, Peter Ohler
 * All rights reserved.
 */

#include "slotcache.h"

#include <errno.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#ifdef HAVE_PTHREAD_MUTEX_INIT
#include <pthread.h>
#else
#include <ruby/thread_native.h>
#endif

#include "ruby/version.h"

// Ruby 4.1 ignores rb_gc_register_mark_object() in a Ractor that did not make
// the class, so from 4.1 on the cache marks the values it has held instead.
// TruffleRuby keeps only registered classes.
#if 40100 <= RUBY_API_VERSION_CODE && !defined(TRUFFLERUBY)
#define SLOT_CACHE_MARKS 1
#else
#define SLOT_CACHE_MARKS 0
#endif

typedef struct _slotNode {
    /* The key is a length byte followed by the key as a string. If the key is longer than 254 characters then the
       length is 255. The key can be for a premature value and in that case the length byte is greater than the length
       of the key. Read that byte back through uint8_t, the way form_key() writes it: a length of 128 or more read as
       a plain char is negative where char is signed, so it never matched the depth. */
    char             *key;
    VALUE             value;
    struct _slotNode *slots[16];
} *SlotNode;

#if SLOT_CACHE_MARKS
// Chunks are never moved or freed, so the mark function can read the values
// it counted under the lock after it lets the lock go.
#define MARK_CHUNK_SIZE 1024

typedef struct _markChunk {
    struct _markChunk *next;
    VALUE              values[MARK_CHUNK_SIZE];
} *MarkChunk;
#endif

// Ractors look up and add class names in parallel, and adding one moves keys
// between nodes. Nodes, keys and mark chunks come from malloc, as a GC can
// wait for every Ractor and one may be waiting for this lock.
struct _slotCache {
    struct _slotNode root;
#if SLOT_CACHE_MARKS
    VALUE        self;
    MarkChunk    marks;
    MarkChunk    last;
    size_t       mark_cnt;
    VALUE       *seen;
    size_t       seen_capa;
    unsigned int seen_shift;
#endif
#ifdef HAVE_PTHREAD_MUTEX_INIT
    pthread_mutex_t mutex;
#else
    rb_nativethread_lock_t mutex;
#endif
};

#ifdef HAVE_PTHREAD_MUTEX_INIT
#define SLOT_LOCK_INIT(c) pthread_mutex_init(&(c)->mutex, NULL)
#define SLOT_LOCK(c) pthread_mutex_lock(&(c)->mutex)
#define SLOT_UNLOCK(c) pthread_mutex_unlock(&(c)->mutex)
#else
#define SLOT_LOCK_INIT(c) rb_nativethread_lock_initialize(&(c)->mutex)
#define SLOT_LOCK(c) rb_nativethread_lock_lock(&(c)->mutex)
#define SLOT_UNLOCK(c) rb_nativethread_lock_unlock(&(c)->mutex)
#endif

static void slot_print(SlotNode cache, unsigned int depth);

#if SLOT_CACHE_MARKS
// rb_gc_mark() calls back into Ruby while ObjectSpace walks references, and
// that can start a GC that calls this again, so the values are marked
// without the lock.
static void slot_cache_mark(void *ptr) {
    SlotCache c = (SlotCache)ptr;
    MarkChunk chunk;
    size_t    cnt;
    size_t    i;

    SLOT_LOCK(c);
    chunk = c->marks;
    cnt   = c->mark_cnt;
    SLOT_UNLOCK(c);
    for (i = 0; i < cnt; i++) {
        if (0 < i && 0 == i % MARK_CHUNK_SIZE) {
            chunk = chunk->next;
        }
        rb_gc_mark(chunk->values[i % MARK_CHUNK_SIZE]);
    }
}

static const rb_data_type_t slot_cache_type = {
    "Ox/SlotCache",
    {
        slot_cache_mark,
        NULL,
        NULL,
    },
    0,
    0,
};
#endif

static char *form_key(const char *s) {
    size_t len = strlen(s);
    char  *d   = malloc(len + 2);

    if (NULL != d) {
        *(uint8_t *)d = (255 <= len) ? 255 : len;
        memcpy(d + 1, s, len + 1);
    }
    return d;
}

static SlotNode node_new(void) {
    SlotNode c = calloc(1, sizeof(struct _slotNode));

    if (NULL != c) {
        c->value = Qundef;
    }
    return c;
}

void slot_cache_new(SlotCache *cache) {
    SlotCache c = calloc(1, sizeof(struct _slotCache));

    if (NULL == c) {
        rb_memerror();
    }
    c->root.value = Qundef;
    SLOT_LOCK_INIT(c);
    *cache = c;
#if SLOT_CACHE_MARKS
    rb_gc_register_address(&c->self);
    c->self = TypedData_Wrap_Struct(0, &slot_cache_type, c);
#endif
}

// Returns NULL when an allocation fails, and the name is then not cached. The
// tree stays whole: at worst it keeps an empty node.
static SlotNode slot_find(SlotNode cache, const char *key) {
    unsigned char *k = (unsigned char *)key;
    SlotNode      *cp;

    for (; '\0' != *k; k++) {
        cp = cache->slots + (unsigned int)(*k >> 4); /* upper 4 bits */
        if (0 == *cp && 0 == (*cp = node_new())) {
            return NULL;
        }
        cache = *cp;
        cp    = cache->slots + (unsigned int)(*k & 0x0F); /* lower 4 bits */
        if (0 == *cp) { /* nothing on this tree so set key and value as a premature key/value pair */
            SlotNode c  = node_new();
            char    *nk = form_key(key);

            if (NULL == c || NULL == nk) {
                free(c);
                free(nk);
                return NULL;
            }
            c->key = nk;
            *cp    = c;
            cache  = c;
            break;
        } else {
            int depth = (int)(k - (unsigned char *)key + 1);

            cache = *cp;

            if ('\0' == *(k + 1)) {    /* exact match */
                if (0 == cache->key) { /* nothing in this spot so take it */
                    if (0 == (cache->key = form_key(key))) {
                        return NULL;
                    }
                    break;
                } else if ((depth == *(uint8_t *)cache->key || 255 < depth) &&
                           0 == strcmp(key, cache->key + 1)) { /* match */
                    break;
                } else { /* have to move the current premature key/value deeper */
                    unsigned char *ck   = (unsigned char *)(cache->key + depth + 1);
                    SlotNode       orig = *cp;
                    SlotNode       hi   = node_new();
                    SlotNode       lo   = node_new();
                    char          *nk   = form_key(key);

                    if (NULL == hi || NULL == lo || NULL == nk) {
                        free(hi);
                        free(lo);
                        free(nk);
                        return NULL;
                    }
                    orig->slots[*ck >> 4] = hi;
                    hi->slots[*ck & 0x0F] = lo;
                    lo->key               = cache->key;
                    lo->value             = cache->value;
                    orig->key             = nk;
                    orig->value           = Qundef;
                }
            } else {                   /* not exact match but on the path */
                if (0 != cache->key) { /* there is a key/value here already */
                    // The key bytes start one past the length byte, so the
                    // comparison has to skip it, the way the exact match above
                    // already does. Comparing from the length byte put it up
                    // against the first character of the name, so the test
                    // never passed and a key of 256 characters or more, where
                    // form_key() clamps the byte to 255 and the depth test can
                    // not answer either, was taken for one in the wrong place.
                    if (depth == *(uint8_t *)cache->key ||
                        (255 <= depth && 0 == strncmp(cache->key + 1, key, (size_t)depth) &&
                         '\0' == cache->key[depth + 1])) { /* key belongs here */
                        continue;
                    } else {
                        unsigned char *ck   = (unsigned char *)(cache->key + depth + 1);
                        SlotNode       orig = *cp;
                        SlotNode       hi   = node_new();
                        SlotNode       lo   = node_new();

                        if (NULL == hi || NULL == lo) {
                            free(hi);
                            free(lo);
                            return NULL;
                        }
                        orig->slots[*ck >> 4] = hi;
                        hi->slots[*ck & 0x0F] = lo;
                        lo->key               = cache->key;
                        lo->value             = cache->value;
                        orig->key             = 0;
                        orig->value           = Qundef;
                    }
                }
            }
        }
    }
    return cache;
}

// A lookup leaves the tree as it is, so a name stays in the shallow node it
// was added in. Moving it down takes two nodes for each character.
static SlotNode slot_lookup(SlotNode node, const char *key) {
    unsigned char *k   = (unsigned char *)key;
    size_t         len = strlen(key);
    uint8_t        lb  = (255 <= len) ? 255 : (uint8_t)len;

    if ('\0' == *k) {
        return node;
    }
    for (; '\0' != *k; k++) {
        if (0 == (node = node->slots[*k >> 4]) || 0 == (node = node->slots[*k & 0x0F])) {
            return NULL;
        }
        if (0 != node->key && lb == *(uint8_t *)node->key && 0 == strcmp(key, node->key + 1)) {
            return node;
        }
    }
    return NULL;
}

VALUE
slot_cache_get(SlotCache cache, const char *key) {
    SlotNode node;
    VALUE    value = Qundef;

    SLOT_LOCK(cache);
    if (NULL != (node = slot_lookup(&cache->root, key))) {
        value = node->value;
    }
    SLOT_UNLOCK(cache);
    return value;
}

#if SLOT_CACHE_MARKS
static size_t seen_slot(VALUE *seen, size_t capa, unsigned int shift, VALUE value) {
    size_t i = (size_t)(((uint64_t)value * 0x9E3779B97F4A7C15ULL) >> shift);

    while (0 != seen[i] && value != seen[i]) {
        i = (i + 1) & (capa - 1);
    }
    return i;
}

// Each value goes in the chunks once, so the GC marks a class once however
// many names lead to it.
static bool mark_add(SlotCache cache, VALUE value) {
    size_t i;

    if (0 < cache->seen_capa &&
        value == cache->seen[seen_slot(cache->seen, cache->seen_capa, cache->seen_shift, value)]) {
        return true;
    }
    if (cache->seen_capa <= (cache->mark_cnt + 1) * 2) {
        size_t       capa  = 0 == cache->seen_capa ? 256 : cache->seen_capa * 2;
        unsigned int shift = 0 == cache->seen_capa ? 56 : cache->seen_shift - 1;
        VALUE       *seen  = calloc(capa, sizeof(VALUE));

        if (NULL == seen) {
            return false;
        }
        for (i = 0; i < cache->seen_capa; i++) {
            if (0 != cache->seen[i]) {
                seen[seen_slot(seen, capa, shift, cache->seen[i])] = cache->seen[i];
            }
        }
        free(cache->seen);
        cache->seen       = seen;
        cache->seen_capa  = capa;
        cache->seen_shift = shift;
    }
    i = cache->mark_cnt % MARK_CHUNK_SIZE;
    if (0 == i) {
        MarkChunk chunk = calloc(1, sizeof(struct _markChunk));

        if (NULL == chunk) {
            return false;
        }
        if (NULL == cache->last) {
            cache->marks = chunk;
        } else {
            cache->last->next = chunk;
        }
        cache->last = chunk;
    }
    cache->last->values[i] = value;
    cache->mark_cnt++;
    cache->seen[seen_slot(cache->seen, cache->seen_capa, cache->seen_shift, value)] = value;

    return true;
}
#else
static bool mark_add(SlotCache cache, VALUE value) {
    return true;
}
#endif

bool slot_cache_set(SlotCache cache, const char *key, VALUE value) {
    SlotNode node;
    bool     changed = false;

    SLOT_LOCK(cache);
    // slot_find() moves a key down even when it is this one, and it can miss a
    // key of 255 or more characters and add a second node, so look first.
    if (NULL == (node = slot_lookup(&cache->root, key))) {
        node = slot_find(&cache->root, key);
    }
    if (NULL != node && value != node->value && mark_add(cache, value)) {
        node->value = value;
        changed     = true;
    }
    SLOT_UNLOCK(cache);
#if !SLOT_CACHE_MARKS
    // The GC does not mark the nodes of the cache, so register the value.
    // That also keeps it from being moved.
    if (changed) {
        rb_gc_register_mark_object(value);
    }
#endif
    return changed;
}

void slot_cache_print(SlotCache cache) {
    /*printf("-------------------------------------------\n");*/
    slot_print(&cache->root, 0);
}

static void slot_print(SlotNode c, unsigned int depth) {
    char         indent[256];
    SlotNode    *cp;
    unsigned int i;

    if (sizeof(indent) - 1 < depth) {
        depth = ((int)sizeof(indent) - 1);
    }
    memset(indent, ' ', depth);
    indent[depth] = '\0';
    for (i = 0, cp = c->slots; i < 16; i++, cp++) {
        if (0 == *cp) {
            /*printf("%s%02u:\n", indent, i);*/
        } else {
            if (0 == (*cp)->key && Qundef == (*cp)->value) {
                printf("%s%02u:\n", indent, i);
            } else {
                const char *vs;
                const char *clas;

                if (Qundef == (*cp)->value) {
                    vs   = "undefined";
                    clas = "";
                } else {
                    VALUE rs = rb_String((*cp)->value);

                    vs   = StringValuePtr(rs);
                    clas = rb_class2name(rb_obj_class((*cp)->value));
                }
                printf("%s%02u: %s = %s (%s)\n", indent, i, (*cp)->key, vs, clas);
            }
            slot_print(*cp, depth + 2);
        }
    }
}
