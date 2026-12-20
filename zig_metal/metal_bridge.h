#ifndef METAL_BRIDGE_H
#define METAL_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

typedef struct MetalCtx MetalCtx;

MetalCtx* metal_init(const void* metallib_bytes, size_t metallib_len, size_t input_size);
uint8_t*  metal_input_ptr(MetalCtx* ctx);
void      metal_warmup(MetalCtx* ctx, uint32_t iters);
void      metal_hash_blake3(MetalCtx* ctx, uint8_t out_digest[32]);
void      metal_destroy(MetalCtx* ctx);

#endif
