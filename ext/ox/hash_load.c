/* hash_load.c
 * Copyright (c) 2011, Peter Ohler
 * All rights reserved.
 */

#include <errno.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ox.h"
#include "ruby.h"

// The approach taken for the hash and has_no_attrs parsing is to push just
// the key on to the stack and then decide what to do on the way up/out.

static VALUE create_top(PInfo pi) {
    volatile VALUE top = rb_hash_new();

    helper_stack_push(&pi->helpers, 0, top, HashCode);
    pi->obj = top;

    return top;
}

// Only membership is ever asked of these. As a list they were walked end to
// end on every close, which is quadratic in the number of repeated elements
// that carry attributes, since each of those adds a mark and only one is
// ever taken back.
static void mark_value(PInfo pi, VALUE val) {
    if (NULL == pi->marked) {
        pi->marked = st_init_numtable();
    }
    st_insert(pi->marked, (st_data_t)val, (st_data_t)1);
}

static bool marked(PInfo pi, VALUE val) {
    return NULL != pi->marked && 0 != st_lookup(pi->marked, (st_data_t)val, NULL);
}

static void unmark(PInfo pi, VALUE val) {
    if (NULL != pi->marked) {
        st_data_t key = (st_data_t)val;

        st_delete(pi->marked, &key, NULL);
    }
}

static void add_str(PInfo pi, VALUE s) {
    Helper         parent = helper_stack_peek(&pi->helpers);
    volatile VALUE a;

    if (0 != pi->options->rb_enc) {
        rb_enc_associate(s, pi->options->rb_enc);
    }
    switch (parent->type) {
    case NoCode:
        parent->obj  = s;
        parent->type = StringCode;
        break;
    case ArrayCode: rb_ary_push(parent->obj, s); break;
    default:
        a = rb_ary_new();
        rb_ary_push(a, parent->obj);
        rb_ary_push(a, s);
        parent->obj  = a;
        parent->type = ArrayCode;
        break;
    }
}

static void add_text(PInfo pi, char *text, size_t len, int closed) {
    VALUE s = rb_str_new(text, len);
    if (0 != pi->options->rb_enc) {
        rb_enc_associate(s, pi->options->rb_enc);
    }
    add_str(pi, s);
}

static void add_cdata(PInfo pi, const char *text, size_t len) {
    VALUE s = rb_str_new2(text);
    if (0 != pi->options->rb_enc) {
        rb_enc_associate(s, pi->options->rb_enc);
    }
    add_str(pi, s);
}

static bool ascii_only(const char *s) {
    for (; '\0' != *s; s++) {
        if (0 != (0x80 & *s)) {
            return false;
        }
    }
    return true;
}

static bool string_keys(PInfo pi) {
    return Qnil != pi->options->element_key_mod || Yes != pi->options->sym_keys;
}

// The key is made at the start tag and held on the stack until the element
// ends. An ID for each name would never be collected, so reuse a Symbol that
// exists and otherwise make a key Ruby can collect.
static void push_element(PInfo pi, const char *name, rb_encoding *enc, VALUE obj, Type type) {
    long           len = (long)strlen(name);
    volatile VALUE key = Qnil;
    Helper         h;

#if HAVE_RB_ENC_INTERNED_STR
    // The same frozen String the Symbol would give, without the Symbol. A
    // broken name in an ASCII compatible encoding goes on to the Symbol,
    // which raises as before.
    if (string_keys(pi)) {
        bool compat = rb_enc_asciicompat(enc);
        bool ascii  = compat && ascii_only(name);

        key = rb_enc_interned_str(name, len, ascii ? rb_usascii_encoding() : enc);
        if (compat && !ascii && ENC_CODERANGE_BROKEN == rb_enc_str_coderange(key)) {
            key = Qnil;
        }
    }
#endif
    // rb_check_symbol_cstr() finds a Symbol without making a String. Like
    // rb_str_intern() it raises on bytes not valid in enc, except that
    // rb_str_intern() takes any bytes declared US-ASCII.
    if (Qnil == key && (rb_usascii_encoding() != enc || ascii_only(name)) && !ox_name_check_can_crash(name, len, enc)) {
        key = rb_check_symbol_cstr(name, len, enc);
    }
    if (Qnil == key) {
        key = rb_str_intern(rb_enc_str_new(name, len, enc));
    }
    h       = helper_stack_push(&pi->helpers, (ID)key, obj, type);
    h->mark = true;
}

static void add_element(PInfo pi, const char *ename, Attr attrs, int hasChildren) {
    rb_encoding *enc = NULL == pi->options->rb_enc ? rb_ascii8bit_encoding() : pi->options->rb_enc;

    if (helper_stack_empty(&pi->helpers)) {
        create_top(pi);
    }
    if (NULL != attrs && NULL != attrs->name) {
        volatile VALUE h = rb_hash_new();
        volatile VALUE key;
        volatile VALUE val;
        volatile VALUE a;

        for (; 0 != attrs->name; attrs++) {
            key = rb_str_new2(attrs->name);
            if (0 != pi->options->rb_enc) {
                rb_enc_associate(key, pi->options->rb_enc);
            }
            if (Qnil != pi->options->attr_key_mod) {
                key = rb_funcall(pi->options->attr_key_mod, ox_call_id, 1, key);
            } else if (Yes == pi->options->sym_keys) {
                key = rb_str_intern(key);
            }
            val = rb_str_new2(attrs->value);
            if (0 != pi->options->rb_enc) {
                rb_enc_associate(val, pi->options->rb_enc);
            }
            rb_hash_aset(h, key, val);
        }
        a = rb_ary_new();
        rb_ary_push(a, h);
        mark_value(pi, a);
        push_element(pi, ename, enc, a, ArrayCode);
    } else {
        push_element(pi, ename, enc, Qnil, NoCode);
    }
}

static void add_element_no_attrs(PInfo pi, const char *ename, Attr attrs, int hasChildren) {
    rb_encoding *enc = pi->options->rb_enc;

    if (helper_stack_empty(&pi->helpers)) {
        create_top(pi);
    }
    push_element(pi, ename, NULL == enc ? rb_ascii8bit_encoding() : enc, Qnil, NoCode);
}

static int umark_hash_cb(VALUE key, VALUE value, VALUE x) {
    unmark((PInfo)x, value);

    return ST_CONTINUE;
}

static void end_element_core(PInfo pi, const char *ename, bool check_marked) {
    Helper         e      = helper_stack_pop(&pi->helpers);
    Helper         parent = helper_stack_peek(&pi->helpers);
    volatile VALUE pobj   = parent->obj;
    volatile VALUE found  = Qundef;
    volatile VALUE a;
    // The popped slot is past the tail mark_pi_cb walks, and on the heap once
    // the stack outgrows its base, so hold its values where the GC can see
    // them before anything below allocates.
    volatile VALUE obj = (NoCode == e->type) ? Qnil : e->obj;
    volatile VALUE key = (VALUE)e->var;

    if (SYMBOL_P(key) && string_keys(pi)) {
        key = rb_sym2str(key);
    }
    if (Qnil != pi->options->element_key_mod) {
        key = rb_funcall(pi->options->element_key_mod, ox_call_id, 1, key);
    }
    // Make sure the parent is a Hash. If not set then make a Hash. If an
    // Array or non-Hash then append to array or create and append.
    switch (parent->type) {
    case NoCode:
        pobj         = rb_hash_new();
        parent->obj  = pobj;
        parent->type = HashCode;
        break;
    case ArrayCode:
        pobj = rb_hash_new();
        rb_ary_push(parent->obj, pobj);
        break;
    case HashCode: found = rb_hash_lookup2(parent->obj, key, Qundef); break;
    default:
        a = rb_ary_new();
        rb_ary_push(a, parent->obj);
        pobj = rb_hash_new();
        rb_ary_push(a, pobj);
        parent->obj  = a;
        parent->type = ArrayCode;
        break;
    }
    if (Qundef == found) {
        rb_hash_aset(pobj, key, obj);
    } else if (RUBY_T_ARRAY == rb_type(found)) {
        if (check_marked && marked(pi, found)) {
            unmark(pi, found);
            a = rb_ary_new();
            rb_ary_push(a, found);
            rb_ary_push(a, obj);
            rb_hash_aset(pobj, key, a);
        } else {
            rb_ary_push(found, obj);
        }
    } else {  // something there other than an array
        if (check_marked && marked(pi, obj)) {
            unmark(pi, obj);
        }
        a = rb_ary_new();
        rb_ary_push(a, found);
        rb_ary_push(a, obj);
        rb_hash_aset(pobj, key, a);
    }
    if (check_marked && NULL != pi->marked && RUBY_T_HASH == rb_type(obj)) {
        rb_hash_foreach(obj, umark_hash_cb, (VALUE)pi);
    }
}

static void end_element(PInfo pi, const char *ename) {
    end_element_core(pi, ename, true);
}

static void end_element_no_attrs(PInfo pi, const char *ename) {
    end_element_core(pi, ename, false);
}

static void finish(PInfo pi) {
    // Called once per yielded entity and once after the loop, so the table has
    // to go with the block.
    if (NULL != pi->marked) {
        st_free_table(pi->marked);
        pi->marked = NULL;
    }
    // The block gets the top Hash, so the next element must not go into it.
    if (!helper_stack_empty(&pi->helpers)) {
        helper_stack_pop(&pi->helpers);
    }
}

static void set_encoding_from_instruct(PInfo pi, Attr attrs) {
    for (; 0 != attrs->name; attrs++) {
        if (0 == strcmp("encoding", attrs->name)) {
            pi->options->rb_enc = ox_xml_encoding(attrs->value);
        }
    }
}

static void instruct(PInfo pi, const char *target, Attr attrs, const char *content) {
    if (0 == strcmp("xml", target)) {
        set_encoding_from_instruct(pi, attrs);
    }
}

struct _parseCallbacks _ox_hash_callbacks = {
    instruct,
    NULL,
    NULL,
    NULL,
    add_text,
    add_element,
    end_element,
    finish,
};

ParseCallbacks ox_hash_callbacks = &_ox_hash_callbacks;

struct _parseCallbacks _ox_hash_cdata_callbacks = {
    instruct,
    NULL,
    NULL,
    add_cdata,
    add_text,
    add_element,
    end_element,
    finish,
};

ParseCallbacks ox_hash_cdata_callbacks = &_ox_hash_cdata_callbacks;

struct _parseCallbacks _ox_hash_no_attrs_callbacks = {
    instruct,
    NULL,
    NULL,
    NULL,
    add_text,
    add_element_no_attrs,
    end_element_no_attrs,
    finish,
};

ParseCallbacks ox_hash_no_attrs_callbacks = &_ox_hash_no_attrs_callbacks;

struct _parseCallbacks _ox_hash_no_attrs_cdata_callbacks = {
    instruct,
    NULL,
    NULL,
    add_cdata,
    add_text,
    add_element_no_attrs,
    end_element_no_attrs,
    finish,
};

ParseCallbacks ox_hash_no_attrs_cdata_callbacks = &_ox_hash_no_attrs_cdata_callbacks;
