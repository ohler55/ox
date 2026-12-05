/* buf.h
 * Copyright (c) 2014, Peter Ohler
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are met:
 *
 *  - Redistributions of source code must retain the above copyright notice, this
 *    list of conditions and the following disclaimer.
 *
 *  - Redistributions in binary form must reproduce the above copyright notice,
 *    this list of conditions and the following disclaimer in the documentation
 *    and/or other materials provided with the distribution.
 *
 *  - Neither the name of Peter Ohler nor the names of its contributors may be
 *    used to endorse or promote products derived from this software without
 *    specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
 * SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
 * CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
 * OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#ifndef OX_BUF_H
#define OX_BUF_H

#include <limits.h>
#include <ruby.h>
#include <ruby/io.h>
#include <stdbool.h>
#include <stdint.h>
#include <unistd.h>

typedef struct _buf {
    char *head;
    char *end;
    char *tail;
    int   fd;
    bool  err;
    bool  closed;
    VALUE io;
    int   io_lost;
    char  base[16384];
} *Buf;

// Why buf_io_ok() stopped the writes to io.
#define BUF_IO_CLOSED 1
#define BUF_IO_REOPENED 2

#if defined(HAVE_RB_IO_CLOSED_P) || defined(TRUFFLERUBY)
#define BUF_IO_RESCUE 1

static VALUE buf_io_descriptor(VALUE io) {
#ifdef TRUFFLERUBY
    // Here rb_io_closed_p() calls io.closed?, so the IOError is rescued instead.
    return INT2FIX(rb_io_descriptor(io));
#else
    return INT2FIX(RTEST(rb_io_closed_p(io)) ? -1 : rb_io_descriptor(io));
#endif
}

static VALUE buf_io_unusable(VALUE data, VALUE err) {
    return INT2FIX(-1);
}
#endif

// The descriptor io has now, or -1 once it is closed, was never opened, or is no
// longer an IO because a Ractor moved it away. Calls none of io's methods. From
// Ruby 3.3 the fd field is deprecated, and rb_io_closed_p() raises only for an
// IO that was never opened.
inline static int buf_io_fd(VALUE io) {
    if (!RB_TYPE_P(io, T_FILE)) {
        return -1;
    }
#ifdef BUF_IO_RESCUE
    return FIX2INT(rb_rescue2(buf_io_descriptor, io, buf_io_unusable, Qnil, rb_eIOError, (VALUE)0));
#else
    rb_io_t *fptr = RFILE(io)->fptr;

    return (NULL == fptr || 0 > fptr->fd) ? -1 : fptr->fd;
#endif
}

// fd is io's descriptor. Once io is closed, or reopened on another number, fd can
// belong to another file, so nothing more is written and io_lost tells why.
inline static bool buf_io_ok(Buf buf) {
    if (Qnil != buf->io && 0 == buf->io_lost) {
        int fd = buf_io_fd(buf->io);

        if (fd != buf->fd) {
            buf->io_lost = (0 > fd) ? BUF_IO_CLOSED : BUF_IO_REOPENED;
        }
    }
    return 0 == buf->io_lost;
}

// Linux takes at most INT_MAX rounded down to the page size per write(), and
// macOS and Windows at most INT_MAX, so split only there. A short write is not
// retried, as a retry can hold off Ctrl-C or raise SIGXFSZ.
inline static bool buf_write(Buf buf, const char *s, size_t len) {
    int    fd  = buf->fd;
    size_t max = SIZE_MAX;

    if (!buf_io_ok(buf)) {
        return false;
    }

#if defined(__linux__)
    long page = sysconf(_SC_PAGESIZE);

    max = INT_MAX;
    if (0 < page) {
        max &= ~((size_t)page - 1);
    }
#elif defined(__APPLE__) || defined(_WIN32)
    max = INT_MAX;
#endif
    do {
        size_t chunk = (len < max) ? len : max;

        if (chunk != (size_t)write(fd, s, chunk)) {
            return false;
        }
        s += chunk;
        len -= chunk;
    } while (0 < len);
    return true;
}

inline static void buf_init(Buf buf, int fd) {
    buf->head   = buf->base;
    buf->end    = buf->base + sizeof(buf->base) - 1;
    buf->tail   = buf->head;
    buf->fd     = fd;
    buf->err    = false;
    buf->closed = false;

    buf->io      = Qnil;
    buf->io_lost = 0;
}

// Only right after buf_init(), while head is still the inline buffer.
inline static void buf_reserve(Buf buf, long size) {
    if (sizeof(buf->base) < (size_t)size) {
        buf->head = ALLOC_N(char, size);
        buf->end  = buf->head + size - 1;
        buf->tail = buf->head;
    }
}

inline static void buf_cleanup(Buf buf) {
    if (buf->base != buf->head) {
        xfree(buf->head);
    }
}

inline static size_t buf_len(Buf buf) {
    return buf->tail - buf->head;
}

inline static void buf_append_string(Buf buf, const char *s, size_t slen) {
    if (buf->err || buf->closed) {
        return;
    }
    if (buf->end <= buf->tail + slen) {
        if (0 != buf->fd) {
            size_t len = buf->tail - buf->head;

            if (0 < len && !buf_write(buf, buf->head, len)) {
                buf->err = true;
                return;
            }
            buf->tail = buf->head;
            // The buffer's capacity, not sizeof(base): buf_reserve() may have
            // taken a larger head.
            if ((size_t)(buf->end - buf->head) <= slen) {
                if (!buf_write(buf, s, slen)) {
                    buf->err = true;
                    return;
                }
                return;
            }
        } else {
            size_t len     = buf->end - buf->head;
            size_t toff    = buf->tail - buf->head;
            size_t new_len = len + slen + len / 2;

            if (buf->base == buf->head) {
                buf->head = ALLOC_N(char, new_len);
                memcpy(buf->head, buf->base, len);
            } else {
                REALLOC_N(buf->head, char, new_len);
            }
            buf->tail = buf->head + toff;
            buf->end  = buf->head + new_len - 2;
        }
    }
    if (0 < slen) {
        memcpy(buf->tail, s, slen);
    }
    buf->tail += slen;
}

inline static void buf_append(Buf buf, char c) {
    if (buf->err || buf->closed) {
        return;
    }
    if (buf->end <= buf->tail) {
        if (0 != buf->fd) {
            size_t len = buf->tail - buf->head;

            if (!buf_write(buf, buf->head, len)) {
                buf->err = true;
            }
            buf->tail = buf->head;
        } else {
            size_t len     = buf->end - buf->head;
            size_t toff    = buf->tail - buf->head;
            size_t new_len = len + len / 2;

            if (buf->base == buf->head) {
                buf->head = ALLOC_N(char, new_len);
                memcpy(buf->head, buf->base, len);
            } else {
                REALLOC_N(buf->head, char, new_len);
            }
            buf->tail = buf->head + toff;
            buf->end  = buf->head + new_len - 2;
        }
    }
    *buf->tail++ = c;
    //*buf->tail = '\0'; // for debugging
}

inline static void buf_finish(Buf buf) {
    if (buf->err || buf->closed) {
        return;
    }
    if (0 != buf->fd) {
        size_t len = buf->tail - buf->head;

        if (0 < len && !buf_write(buf, buf->head, len)) {
            buf->err = true;
        }
        if (buf_io_ok(buf)) {
            fsync(buf->fd);
        }
        buf->tail = buf->head;
    }
}

#endif /* OX_BUF_H */
