; A signed add can be linear modulo i32 without its sign-extended lanes
; being adjacent. At b = INT32_MAX, lanes 0 and 1 are 4 GiB apart.
; RUN: %{ispc-opt} --target=sse4-i32x4 --addressing=32 --passes=improve-memory-ops %s -o - | FileCheck %s
; REQUIRES: X86_ENABLED

target datalayout = "e-p:64:64"

declare <4 x i8> @__pseudo_gather64_i8(<4 x i64>, <4 x i32>)
declare <4 x i8> @__pseudo_gather_factored_base_offsets32_i8(ptr, <4 x i32>, i32, <4 x i32>, <4 x i32>)
declare <4 x i8> @__pseudo_gather_factored_base_offsets64_i8(ptr, <4 x i64>, i32, <4 x i64>, <4 x i32>)
declare <4 x i8> @__pseudo_gather_base_offsets64_i8(ptr, i32, <4 x i64>, <4 x i32>)
declare <4 x i8> @__masked_load_i8(ptr, <4 x i32>)

; Converting a general gather to the factored32 form removes the explicit
; sign extension. The builtin still sign-extends each lane separately.
; CHECK-LABEL: define <4 x i8> @narrowed(
; CHECK: call <4 x i8> @__pseudo_gather_factored_base_offsets32_i8(ptr {{[^,]+}}, <4 x i32> %lanes, i32 1,
define <4 x i8> @narrowed(ptr %base, i32 %b) {
  %s = insertelement <4 x i32> poison, i32 %b, i32 0
  %splat = shufflevector <4 x i32> %s, <4 x i32> poison, <4 x i32> zeroinitializer
  %lanes = add <4 x i32> %splat, <i32 0, i32 1, i32 2, i32 3>
  %wide = sext <4 x i32> %lanes to <4 x i64>
  %p = ptrtoint ptr %base to i64
  %one = insertelement <4 x i64> poison, i64 %p, i32 0
  %bases = shufflevector <4 x i64> %one, <4 x i64> poison, <4 x i32> zeroinitializer
  %addresses = add <4 x i64> %bases, %wide
  %r = call <4 x i8> @__pseudo_gather64_i8(<4 x i64> %addresses, <4 x i32> splat (i32 -1))
  ret <4 x i8> %r
}

; Adding the same constant to each widened lane does not restore adjacency.
; CHECK-LABEL: define <4 x i8> @nested(
; CHECK: call <4 x i8> @__pseudo_gather_base_offsets64_i8(ptr %base, i32 1, <4 x i64> %offset,
define <4 x i8> @nested(ptr %base, i32 %b) {
  %s = insertelement <4 x i32> poison, i32 %b, i32 0
  %splat = shufflevector <4 x i32> %s, <4 x i32> poison, <4 x i32> zeroinitializer
  %lanes = add <4 x i32> %splat, <i32 0, i32 1, i32 2, i32 3>
  %wide = sext <4 x i32> %lanes to <4 x i64>
  %offset = add <4 x i64> %wide, splat (i64 4)
  %r = call <4 x i8> @__pseudo_gather_base_offsets64_i8(ptr %base, i32 1, <4 x i64> %offset, <4 x i32> splat (i32 -1))
  ret <4 x i8> %r
}

; Even nsw on the wide add does not prove its truncation preserves stride.
; CHECK-LABEL: define <4 x i8> @truncated(
; CHECK: call <4 x i8> @__pseudo_gather_base_offsets64_i8(ptr %base, i32 1, <4 x i64> %offset,
define <4 x i8> @truncated(ptr %base, i64 %b) {
  %s = insertelement <4 x i64> poison, i64 %b, i32 0
  %splat = shufflevector <4 x i64> %s, <4 x i64> poison, <4 x i32> zeroinitializer
  %lanes = add nsw <4 x i64> %splat, <i64 0, i64 1, i64 2, i64 3>
  %narrow = trunc <4 x i64> %lanes to <4 x i32>
  %offset = sext <4 x i32> %narrow to <4 x i64>
  %r = call <4 x i8> @__pseudo_gather_base_offsets64_i8(ptr %base, i32 1, <4 x i64> %offset, <4 x i32> splat (i32 -1))
  ret <4 x i8> %r
}
