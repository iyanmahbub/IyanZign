//
//  CoreBridge.h
//  IyanZignCore
//
//  C surface of the framework. The engine is written in Swift, but a handful of
//  call sites (an app extension's principal class lookup, a diagnostics tool)
//  need a stable symbol that does not depend on the Swift runtime. Everything
//  here is inline, so the header adds no link dependency of its own.
//

#ifndef IYANZIGN_CORE_BRIDGE_H
#define IYANZIGN_CORE_BRIDGE_H

#include <stdint.h>

/// Opaque handle reserved for a future C shim.
typedef struct IZCoreBridgeContext IZCoreBridgeContext;

/// Engine version encoded as MAJOR * 10000 + MINOR * 100 + PATCH.
static inline uint32_t IZCoreBridgeVersion(void) {
    return 100;
}

/// Whether the engine exposes the module named `index`.
///
/// Module order matches `IZCore.modules`: support, network, signer, runtime,
/// tunnel, just-in-time compilation, and backup.
static inline int IZCoreBridgeHasModule(uint32_t index) {
    return index < 7;
}

#endif /* IYANZIGN_CORE_BRIDGE_H */
