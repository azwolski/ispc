; REQUIRES: X86_ENABLED
; RUN: %{ispc-opt} --arch=x86-64 --target=avx2-i32x8 --passes=scalarize %s -o - | FileCheck %s

; Only the extracted lanes of the vector extension feed scalar addresses.
define i8 @exclusive_load(ptr %indices, ptr %data) {
; CHECK-LABEL: define i8 @exclusive_load(
; CHECK: [[L0:%.*]] = extractelement <8 x i32> %idx, i32 0
; CHECK-NEXT: [[O0:%.*]] = zext nneg i32 [[L0]] to i64
; CHECK-NEXT: getelementptr i8, ptr %data, i64 [[O0]]
; CHECK: [[L7:%.*]] = extractelement <8 x i32> %idx, i32 7
; CHECK-NEXT: [[O7:%.*]] = zext nneg i32 [[L7]] to i64
; CHECK-NEXT: getelementptr i8, ptr %data, i64 [[O7]]
  %idx = load <8 x i32>, ptr %indices, align 4
  %wide = zext nneg <8 x i32> %idx to <8 x i64>
  %x = extractelement <8 x i64> %wide, i32 0
  %a = getelementptr i8, ptr %data, i64 %x
  %v = load i8, ptr %a, align 1
  %y = extractelement <8 x i64> %wide, i32 7
  %b = getelementptr i8, ptr %data, i64 %y
  %w = load i8, ptr %b, align 1
  %result = xor i8 %v, %w
  ret i8 %result
}

; Keeping a vector use of the loaded indices can prevent eliminating the load.
define i8 @shared_load(ptr %indices, ptr %data, ptr %saved) {
; CHECK-LABEL: define i8 @shared_load(
; CHECK: store <8 x i32> %idx, ptr %saved
; CHECK: %wide = zext <8 x i32> %idx to <8 x i64>
  %idx = load <8 x i32>, ptr %indices, align 4
  store <8 x i32> %idx, ptr %saved, align 4
  %wide = zext <8 x i32> %idx to <8 x i64>
  %x = extractelement <8 x i64> %wide, i32 0
  %a = getelementptr i8, ptr %data, i64 %x
  %v = load i8, ptr %a, align 1
  %y = extractelement <8 x i64> %wide, i32 7
  %b = getelementptr i8, ptr %data, i64 %y
  %w = load i8, ptr %b, align 1
  %result = xor i8 %v, %w
  ret i8 %result
}

; Do not scalarize when an extracted offset feeds a vector GEP.
define <8 x ptr> @vector_gep(ptr %indices, <8 x ptr> %ptrs) {
; CHECK-LABEL: define <8 x ptr> @vector_gep(
; CHECK: %wide = zext <8 x i32> %idx to <8 x i64>
; CHECK-NEXT: %x = extractelement <8 x i64> %wide, i32 0
  %idx = load <8 x i32>, ptr %indices, align 4
  %wide = zext <8 x i32> %idx to <8 x i64>
  %x = extractelement <8 x i64> %wide, i32 0
  %gep = getelementptr i8, <8 x ptr> %ptrs, i64 %x
  ret <8 x ptr> %gep
}
