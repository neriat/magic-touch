// layout_checks.c
// Compile-time and runtime checks of the struct layouts declared in
// CMultitouch.h. M0 placeholder: the real checks arrive in M1.

#include "CMultitouch.h"

int32_t cmt_header_layout_version(void) {
    return CMT_HEADER_LAYOUT_VERSION;
}
