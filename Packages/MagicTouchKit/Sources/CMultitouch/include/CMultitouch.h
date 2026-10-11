// CMultitouch.h
// Declarations for the private MultitouchSupport.framework types and
// function-pointer typedefs. Nothing here links against the framework;
// MTSBridge resolves the symbols at runtime with dlopen/dlsym (docs/03).
//
// M0 placeholder: the real declarations arrive in M1.

#ifndef CMULTITOUCH_H
#define CMULTITOUCH_H

#include <stdint.h>

/// Version of this header's struct layout declarations. Bumped whenever the
/// declared layout changes, so MTSBridge can validate it at startup.
#define CMT_HEADER_LAYOUT_VERSION 0

/// Returns CMT_HEADER_LAYOUT_VERSION. Defined in layout_checks.c.
int32_t cmt_header_layout_version(void);

#endif /* CMULTITOUCH_H */
