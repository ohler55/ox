/* base64.h
 * Copyright (c) 2011, Peter Ohler
 * All rights reserved.
 */

#ifndef BASE64_H
#define BASE64_H

typedef unsigned char uchar;

#define b64_size(len) ((len + 2) / 3 * 4)

extern unsigned long b64_orig_size(const char *text);

extern void to_base64(const uchar *src, long len, char *b64);
// size counts the terminator, so pass b64_orig_size() + 1.
extern unsigned long from_base64(const char *b64, uchar *str, unsigned long size);

#endif /* BASE64_H */
