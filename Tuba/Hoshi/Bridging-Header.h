// hoshidicts needs Swift's C++ interop, which would otherwise give Tuba's C
// stemmer declarations C++ linkage and break linking.
#pragma once
#ifdef __cplusplus
extern "C" {
#endif
#include "../Snowball/FlowStem.h"
#ifdef __cplusplus
}
#endif

#include "../Immersion/Align/KitsuneShim.h"
