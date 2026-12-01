// Checks that narrow byte gathers and scatters with uniform base and constant
// lane deltas stay in factored form on Nova Lake and do not materialize vector
// broadcasts or vector index extensions in the inner loop.

// RUN: %{ispc} %s --target=avx10.2nvl-x4 --arch=x86-64 --nowrap -O2 --woff --emit-asm -o - | FileCheck %s
// RUN: %{ispc} %s --target=avx10.2nvl-x8 --arch=x86-64 --nowrap -O2 --woff --emit-asm -o - | FileCheck %s
// RUN: %{ispc} %s --target=avx10.2nvl-x16 --arch=x86-64 --nowrap -O2 --woff --emit-asm -o - | FileCheck %s

// REQUIRES: X86_ENABLED && !MACOS_HOST && LLVM_22_0+

// CHECK-LABEL: broadcast4___
// CHECK: [[LOOP:\.?LBB[0-9_]+]]:{{.*}}Inner Loop Header
// CHECK-NOT: vpbroadcastd
// CHECK-NOT: vpmovzxdq
// CHECK-NOT: vpmovsxdq
// CHECK: j{{[a-z]+}} {{[[:space:]]*}}[[LOOP]]
unmasked void broadcast4(uniform int8 src[], uniform int8 dst[], uniform int n) {
    foreach (i = 0 ... n) {
        dst[i] = src[i & ~3];
    }
}

// CHECK-LABEL: stride2___
// CHECK: [[STRIDE_LOOP:\.?LBB[0-9_]+]]:{{.*}}Inner Loop Header
// CHECK-NOT: vpbroadcastd
// CHECK-NOT: vpmovzxdq
// CHECK-NOT: vpmovsxdq
// CHECK: j{{[a-z]+}} {{[[:space:]]*}}[[STRIDE_LOOP]]
unmasked void stride2(uniform int8 src[], uniform int8 dst[], uniform int n) {
    foreach (i = 0 ... n) {
        dst[i] = src[2 * i];
    }
}

// CHECK-LABEL: scatter_stride2___
// CHECK: [[SCATTER_LOOP:\.?LBB[0-9_]+]]:{{.*}}Inner Loop Header
// CHECK-NOT: vpbroadcastd
// CHECK-NOT: vpmovzxdq
// CHECK-NOT: vpmovsxdq
// CHECK: j{{[a-z]+}} {{[[:space:]]*}}[[SCATTER_LOOP]]
unmasked void scatter_stride2(uniform int8 src[], uniform int8 dst[], uniform int n) {
    foreach (i = 0 ... n) {
        dst[2 * i] = src[i];
    }
}
