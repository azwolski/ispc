; A factored i32 offset is sign-extended before adding the displacement.
; Neither a wrapping add nor a newly out-of-range displacement may be split.
; RUN: %{ispc-opt} --target=sse4-i32x4 --addressing=32 --passes=improve-memory-ops %s -o - | FileCheck %s
; REQUIRES: X86_ENABLED

declare <4 x i8> @__pseudo_gather_factored_base_offsets32_i8(ptr, <4 x i32>, i32, <4 x i32>, <4 x i32>)

; At x = INT32_MAX this address is base - 2^31, not base + 2^31.
; CHECK-LABEL: @wrap(
; CHECK: call <4 x i8> @__pseudo_gather_factored_base_offsets32_i8(ptr %base, <4 x i32> %sum, i32 1, <4 x i32> zeroinitializer,
define <4 x i8> @wrap(ptr %base, <4 x i32> %x, <4 x i32> %mask) {
  %sum = add <4 x i32> %x, splat (i32 1)
  %r = call <4 x i8> @__pseudo_gather_factored_base_offsets32_i8(ptr %base, <4 x i32> %sum, i32 1, <4 x i32> zeroinitializer, <4 x i32> %mask)
  ret <4 x i8> %r
}

; At x = 0 the address is base + 2^31. The new delta alone would not fit.
; CHECK-LABEL: @delta_overflow(
; CHECK: call <4 x i8> @__pseudo_gather_factored_base_offsets32_i8(ptr %base, <4 x i32> %sum, i32 1, <4 x i32> splat (i32 2147483647),
define <4 x i8> @delta_overflow(ptr %base, <4 x i32> %x, <4 x i32> %mask) {
  %sum = add nsw <4 x i32> %x, splat (i32 1)
  %r = call <4 x i8> @__pseudo_gather_factored_base_offsets32_i8(ptr %base, <4 x i32> %sum, i32 1, <4 x i32> splat (i32 2147483647), <4 x i32> %mask)
  ret <4 x i8> %r
}
