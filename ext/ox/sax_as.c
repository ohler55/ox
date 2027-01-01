/* sax_as.c
 * Copyright (c) 2011, Peter Ohler
 * All rights reserved.
 */

#include <ctype.h>
#include <errno.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <strings.h>
#include <sys/types.h>
#if HAVE_SYS_UIO_H
#include <sys/uio.h>
#endif
#include <time.h>
#include <unistd.h>

#include "ox.h"
#include "ruby.h"
#include "ruby/version.h"
#include "sax.h"
#include "time_conv.h"

static VALUE parse_double_time(const char *text) {
    ox_time_t   v   = 0;
    long        v2  = 0;
    const char *dot = 0;
    char        c;
    bool        neg = false;

    // A time before the epoch is written as a sign followed by the magnitude.
    if ('-' == *text) {
        neg = true;
        text++;
    }
    for (; '.' != *text; text++) {
        c = *text;
        if (c < '0' || '9' < c) {
            return Qnil;
        }
        // Past the largest ox_time_t the seconds would wrap to whatever the document
        // picked, so leave a count that long to the parsers below.
        if ((OX_TIME_MAX - (c - '0')) / 10 < v) {
            return Qnil;
        }
        v = 10 * v + (ox_time_t)(c - '0');
    }
    dot = text++;
    for (; '\0' != *text && text - dot <= 9; text++) {
        c = *text;
        if (c < '0' || '9' < c) {
            // Anything may follow microseconds, a line break for example.
            if (6 < text - dot) {
                break;
            }
            return Qnil;
        }
        v2 = 10 * v2 + (long)(c - '0');
    }
    for (; text - dot <= 9; text++) {
        v2 *= 10;
    }
    if (neg) {
        // ox_time_nano_new() wants a non negative nanosecond count, so the
        // fraction goes back into the second count the way dump_time_thin()
        // took it out.
        if (0 == v2) {
            v = -v;
        } else {
            v  = -v - 1;
            v2 = 1000000000L - v2;
        }
    }
    return ox_time_nano_new(v, v2);
}

typedef struct _tp {
    int  cnt;
    char end;
    char alt;
} *Tp;

static VALUE parse_xsd_time(const char *text) {
    long       cargs[10];
    long      *cp = cargs;
    long       v;
    int        i;
    char       c       = '\0';
    struct _tp tpa[10] = {{4, '-', '-'},
                          {2, '-', '-'},
                          {2, 'T', ' '},
                          {2, ':', ':'},
                          {2, ':', ':'},
                          {2, '.', '.'},
                          {9, '+', '-'},
                          {2, ':', ':'},
                          {2, '\0', '\0'},
                          {0, '\0', '\0'}};
    Tp         tp      = tpa;
    long       nsec    = 0;
    long       offset;
    bool       neg = false;

    memset(cargs, 0, sizeof(cargs));
    for (; 0 != tp->cnt; tp++) {
        for (i = tp->cnt, v = 0; 0 < i; text++, i--) {
            c = *text;
            if (c < '0' || '9' < c) {
                if ('\0' == c || tp->end == c || tp->alt == c) {
                    break;
                }
                return Qnil;
            }
            v = 10 * v + (long)(c - '0');
        }
        // A field needs a digit, and only the fraction may be cut short by the
        // end of the text, because the offset is optional. The offset minutes may
        // also be a single zero, as in "+5:0".
        if (tp->cnt == i || ('\0' == c && '+' != tp->end && ('\0' != tp->end || 0 != v))) {
            return Qnil;
        }
        // The fraction is the only field terminated by the offset sign, and the
        // sign is the only place the offset's direction is written down.
        if ('+' == tp->end) {
            nsec = v;
            for (; 0 < i; i--) {
                nsec *= 10;
            }
            neg = ('-' == *text);
        }
        if ('\0' == c) {
            break;
        }
        c = *text++;
        if (tp->end != c && tp->alt != c) {
            return Qnil;
        }
        *cp++ = v;
    }
    // The civil conversion normalises out-of-range fields instead of
    // rejecting them, so "2020-99-99T99:99:99.999+99:99" used to come
    // back as a date in 2028. An xsd time with a month of 99 is not a
    // time at all; let the caller fall back.
    // 24:00:00 is the end of the day.
    if (cargs[1] < 1 || 12 < cargs[1] || cargs[2] < 1 || 31 < cargs[2] || 24 < cargs[3] ||
        (24 == cargs[3] && (0 != cargs[4] || 0 != cargs[5])) || 59 < cargs[4] || 60 < cargs[5] || 14 < cargs[7] ||
        59 < cargs[8] || (14 == cargs[7] && 0 != cargs[8])) {
        return Qnil;
    }
    offset = cargs[7] * 3600 + cargs[8] * 60;
    if (neg) {
        offset = -offset;
    }
    // mktime() would read the wall clock as local time and throw the offset
    // away, and returns -1 for everything before the epoch on Windows.
    return ox_time_nano_new(
        (ox_time_t)(ox_epoch_from_civil(cargs[0], cargs[1], cargs[2], cargs[3], cargs[4], cargs[5]) - offset),
        nsec);
}

// A Value is only attached to the drive while the value() or attr_value()
// callback it was passed to runs. Outside of that the drive is gone or reading
// something else.
static SaxDrive value_drive(VALUE self) {
    SaxDrive dr;

    TypedData_Get_Struct(self, struct _saxDrive, &ox_sax_value_type, dr);
    if (NULL == dr) {
        rb_raise(ox_arg_error_class, "Ox::Sax::Value can only be used in the callback it was passed to.\n");
    }
    return dr;
}

/* call-seq: as_s()
 *
 * *return* value as an String.
 */
static VALUE sax_value_as_s(VALUE self) {
    SaxDrive       dr;
    volatile VALUE rs;
    char          *s;

    dr = value_drive(self);

    if ('\0' == *dr->buf.str) {
        return Qnil;
    }
    // Collapse a copy. dr->buf.str is what the next as_s reads, so collapsing it
    // in place decoded the value once more on every call: &amp;lt; came back as
    // &lt; and then as <.
    rs = rb_str_new2(dr->buf.str);
    s  = RSTRING_PTR(rs);
    if (dr->options.convert_special) {
        ox_sax_collapse_special(dr, s, dr->buf.pos, dr->buf.line, dr->buf.col);
    }
    switch (dr->options.skip) {
    case CrSkip: buf_collapse_return(s); break;
    case SpcSkip: buf_collapse_white(s); break;
    default: break;
    }
    rb_str_set_len(rs, (long)strlen(s));
    if (0 != dr->encoding) {
        rb_enc_associate(rs, dr->encoding);
    }
    return rs;
}

/* call-seq: as_sym()
 *
 * *return* value as an Symbol.
 */
static VALUE sax_value_as_sym(VALUE self) {
    SaxDrive dr;

    dr = value_drive(self);

    if ('\0' == *dr->buf.str) {
        return Qnil;
    }
    return str2sym(dr, dr->buf.str, strlen(dr->buf.str), 0);
}

/* call-seq: as_f()
 *
 * *return* value as an Float.
 */
static VALUE sax_value_as_f(VALUE self) {
    SaxDrive       dr;
    volatile VALUE rs;
    char          *s;
    char          *end;
    double         v;

    dr = value_drive(self);
    s  = dr->buf.str;

    if ('\0' == *s) {
        return Qnil;
    }
    if (dr->options.convert_special && NULL != strchr(s, '&')) {
        rs = rb_str_new2(s);
        s  = RSTRING_PTR(rs);
        ox_sax_collapse_special(dr, s, dr->buf.pos, dr->buf.line, dr->buf.col);
    }
    v = strtod(s, &end);
    if (end == s) {
        rb_raise(ox_arg_error_class, "Not a valid Float.\n");
    }
    while (isspace((unsigned char)*end)) {
        end++;
    }
    if ('\0' != *end) {
        rb_raise(ox_arg_error_class, "Not a valid Float.\n");
    }
    return rb_float_new(v);
}

/* call-seq: as_i()
 *
 * *return* value as an Fixnum.
 */
static VALUE sax_value_as_i(VALUE self) {
    SaxDrive    dr;
    const char *s;
    long        n   = 0;
    int         neg = 0;
    bool        big = false;

    dr = value_drive(self);
    s  = dr->buf.str;

    if ('\0' == *s) {
        return Qnil;
    }
    if ('-' == *s) {
        neg = 1;
        s++;
    } else if ('+' == *s) {
        s++;
    }
    if ('\0' == *s) {
        rb_raise(ox_arg_error_class, "Not a valid Fixnum.\n");
    }
    for (; '\0' != *s; s++) {
        if ('0' <= *s && *s <= '9') {
            // Past LONG_MAX n would wrap to whatever value the document picked, so
            // stop there and let Ruby build the Integer once the rest is checked.
            if (big || (LONG_MAX - (*s - '0')) / 10 < n) {
                big = true;
            } else {
                n = n * 10 + (*s - '0');
            }
        } else {
            rb_raise(ox_arg_error_class, "Not a valid Fixnum.\n");
        }
    }
    if (big) {
        return rb_cstr_to_inum(dr->buf.str, 10, 0);
    }
    if (neg) {
        n = -n;
    }
    return LONG2NUM(n);
}

/* call-seq: as_time()
 *
 * *return* value as an Time.
 */
static VALUE sax_value_as_time(VALUE self) {
    SaxDrive    dr;
    const char *str;
    VALUE       t;

    dr  = value_drive(self);
    str = dr->buf.str;

    if ('\0' == *str) {
        return Qnil;
    }
    if (Qnil == (t = parse_double_time(str)) && Qnil == (t = parse_xsd_time(str))) {
        VALUE args[1];

        /*printf("**** time parse\n"); */
        *args = rb_str_new2(str);
        t     = rb_funcall2(ox_time_class, ox_parse_id, 1, args);
    }
    return t;
}

/* call-seq: as_bool()
 *
 * *return* value as an boolean.
 */
static VALUE sax_value_as_bool(VALUE self) {
    SaxDrive dr;

    dr = value_drive(self);
    if ('\0' == *dr->buf.str) {
        return Qnil;
    }
    // XML Schema boolean values are true, false, 1 and 0.
    return (0 == strcasecmp("true", dr->buf.str) || 0 == strcmp("1", dr->buf.str)) ? Qtrue : Qfalse;
}

/* call-seq: empty()
 *
 * *return* true if the value is empty.
 */
static VALUE sax_value_empty(VALUE self) {
    SaxDrive dr;

    dr = value_drive(self);
    return ('\0' == *dr->buf.str) ? Qtrue : Qfalse;
}

/* Document-class: Ox::Sax::Value
 *
 * Values in the SAX callbacks. They can be converted to various different
 * types. with the _as_x()_ methods.
 */
void ox_sax_define(void) {
#if 0
    ox = rb_define_module("Ox");
#if RUBY_API_VERSION_CODE >= 30200
    sax_module = rb_define_class_under(ox, "Sax", rb_cObject);
#endif
#endif
    VALUE sax_module = rb_const_get_at(Ox, rb_intern("Sax"));

    ox_sax_value_class = rb_define_class_under(sax_module, "Value", rb_cObject);
#if RUBY_API_VERSION_CODE >= 30200
    rb_undef_alloc_func(ox_sax_value_class);
#endif

    rb_define_method(ox_sax_value_class, "as_s", sax_value_as_s, 0);
    rb_define_method(ox_sax_value_class, "as_sym", sax_value_as_sym, 0);
    rb_define_method(ox_sax_value_class, "as_i", sax_value_as_i, 0);
    rb_define_method(ox_sax_value_class, "as_f", sax_value_as_f, 0);
    rb_define_method(ox_sax_value_class, "as_time", sax_value_as_time, 0);
    rb_define_method(ox_sax_value_class, "as_bool", sax_value_as_bool, 0);
    rb_define_method(ox_sax_value_class, "empty?", sax_value_empty, 0);
}
