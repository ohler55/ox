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

#include <errno.h>
#include <fcntl.h>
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
    char *next;  // after what is written of a blocked buffer, otherwise head
    long  size;  // from head to end, before a full fd made the buffer grow
    int   fd;
    bool  err;
    bool  closed;
    bool  blocked;  // a nonblocking fd is full, buf_drain() writes the rest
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

inline static bool buf_would_block(int fd, ssize_t cnt) {
#ifdef _WIN32
    // Pipes and sockets block there by default, and fcntl() can not tell.
    return false;
#else
    int flags;

    if (0 > cnt) {
        return EAGAIN == errno || EWOULDBLOCK == errno;
    }
    flags = fcntl(fd, F_GETFL);

    return 0 <= flags && 0 != (flags & O_NONBLOCK);
#endif
}

// Returns how much was written. If that is not all, either err or blocked is
// set.
//
// Linux takes at most INT_MAX rounded down to the page size per write(), and
// macOS and Windows at most INT_MAX, so split only there. A short write to a
// blocking fd is an error, as a retry can hold off Ctrl-C or raise SIGXFSZ.
static size_t buf_write(Buf buf, const char *s, size_t len) {
    int    fd   = buf->fd;
    size_t max  = SIZE_MAX;
    size_t left = len;

    if (!buf_io_ok(buf)) {
        buf->err = true;
        return 0;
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
    while (0 < left) {
        size_t  chunk = (left < max) ? left : max;
        ssize_t cnt   = write(fd, s, chunk);

        if (chunk != (size_t)cnt) {
            if (!buf_would_block(fd, cnt)) {
                buf->err = true;
                break;
            }
            buf->blocked = true;
            if (0 < cnt) {
                left -= cnt;
            }
            break;
        }
        s += chunk;
        left -= chunk;
    }
    return len - left;
}

// Writes what the buffer holds. What a full fd does not take stays in it.
static void buf_flush(Buf buf) {
    size_t cnt;

    buf->blocked = false;
    cnt          = buf_write(buf, buf->next, buf->tail - buf->next);
    if (buf->blocked) {
        buf->next += cnt;
    } else {
        buf->next = buf->head;
        buf->tail = buf->head;
        buf->end  = buf->head + buf->size;
    }
}

static void buf_wait(Buf buf) {
    struct timeval second = {1, 0};

#ifdef HAVE_RB_IO_MAYBE_WAIT_WRITABLE
    // Raises for a frozen IO, which can be written to.
    if (Qnil != buf->io && !OBJ_FROZEN(buf->io)) {
        int ready = rb_io_maybe_wait_writable(EAGAIN, buf->io, Qnil);

        if (0 == ready) {
#ifdef HAVE_RB_IO_TIMEOUT
            // For IO#timeout. From Ruby 3.4 the call above raises this.
            rb_raise(rb_eIOTimeoutError, "Blocking operation timed out!");
#endif
        }
        return;
    }
#endif
    // From Ruby 4.0 a close by another thread does not end this wait, so the
    // caller has to look again.
    rb_wait_for_single_fd(buf->fd, RB_WAITFD_OUT, &second);
}

// Waits until a full fd has taken all of the buffer. This can raise and can run
// other threads, so call it only while no pointer into a String is in use. The
// buffer keeps what is not written, so the builder can go on after a raise.
inline static void buf_drain(Buf buf) {
    while (buf->blocked) {
        if (buf_io_ok(buf)) {
            buf_wait(buf);
        }
        if (buf->blocked) {
            buf_flush(buf);
        }
    }
}

inline static void buf_init(Buf buf, int fd) {
    buf->head   = buf->base;
    buf->end    = buf->base + sizeof(buf->base) - 1;
    buf->tail   = buf->head;
    buf->next   = buf->head;
    buf->size   = buf->end - buf->head;
    buf->fd     = fd;
    buf->err    = false;
    buf->closed = false;

    buf->blocked = false;
    buf->io      = Qnil;
    buf->io_lost = 0;
}

// Only right after buf_init(), while head is still the inline buffer.
inline static void buf_reserve(Buf buf, long size) {
    if (sizeof(buf->base) < (size_t)size) {
        buf->head = ALLOC_N(char, size);
        buf->end  = buf->head + size - 1;
        buf->tail = buf->head;
        buf->next = buf->head;
        buf->size = size - 1;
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

// Makes room for slen more, without writing anything.
static void buf_grow(Buf buf, size_t slen) {
    size_t len     = buf->end - buf->head;
    size_t toff    = buf->tail - buf->head;
    size_t noff    = buf->next - buf->head;
    size_t new_len = len + slen + len / 2;

    if (buf->base == buf->head) {
        buf->head = ALLOC_N(char, new_len);
        memcpy(buf->head, buf->base, len);
    } else {
        REALLOC_N(buf->head, char, new_len);
    }
    buf->tail = buf->head + toff;
    buf->next = buf->head + noff;
    buf->end  = buf->head + new_len - 2;
}

// Appends what does not fit in the buffer as it is.
static void buf_append_full(Buf buf, const char *s, size_t slen) {
    if (0 != buf->fd && !buf->blocked) {
        buf_flush(buf);
        // The buffer's capacity, not sizeof(base): buf_reserve() may have taken a
        // larger head.
        if (!buf->err && !buf->blocked && (size_t)(buf->end - buf->head) <= slen) {
            size_t cnt = buf_write(buf, s, slen);

            s += cnt;
            slen -= cnt;
        }
        if (buf->err) {
            return;
        }
    }
    if (buf->end <= buf->tail + slen) {
        buf_grow(buf, slen);
    }
    if (0 < slen) {
        memcpy(buf->tail, s, slen);
        buf->tail += slen;
    }
}

inline static void buf_append_string(Buf buf, const char *s, size_t slen) {
    if (buf->err || buf->closed) {
        return;
    }
    if (buf->end <= buf->tail + slen) {
        buf_append_full(buf, s, slen);
        return;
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
        buf_append_full(buf, &c, 1);
        return;
    }
    *buf->tail++ = c;
    //*buf->tail = '\0'; // for debugging
}

inline static void buf_sync(Buf buf) {
    if (!buf->err && !buf->closed && 0 != buf->fd && buf_io_ok(buf)) {
        fsync(buf->fd);
    }
}

#endif /* OX_BUF_H */
