/*
  Copyright (c) 2024-2026, Intel Corporation

  SPDX-License-Identifier: BSD-3-Clause
*/

#include "ScalarizePass.h"
#include "builtins-decl.h"

#include "llvm/ADT/STLExtras.h"
#include "llvm/Analysis/TargetTransformInfo.h"
#include "llvm/IR/IRBuilder.h"
#include "llvm/Transforms/Utils/Local.h"

namespace ispc {

using namespace llvm::PatternMatch;

static llvm::Value *lMatchAndScalarize(llvm::Instruction *inst) {
    llvm::Value *Vec = nullptr, *OutZeroMask = nullptr;
    llvm::BinaryOperator *BO = nullptr;
    if (!match(inst, m_Shuffle(m_BinOp(BO), m_Poison(), m_ZeroMask())) &&
        !match(inst, m_Shuffle(m_BinOp(BO), m_Undef(), m_ZeroMask()))) {
        return nullptr;
    }

    llvm::ShuffleVectorInst *SVI = llvm::cast<llvm::ShuffleVectorInst>(inst);
    OutZeroMask = SVI->getShuffleMaskForBitcode();

    llvm::BinaryOperator::BinaryOps Opc = BO->getOpcode();
    llvm::Value *Op1 = nullptr, *Op2 = nullptr;
    if (match(BO, m_BinOp(m_InsertElt(m_Undef(), m_Value(Op1), m_ZeroInt()), m_Value(Vec))) ||
        match(BO, m_BinOp(m_Value(Vec), m_InsertElt(m_Undef(), m_Value(Op2), m_ZeroInt())))) {

        if (llvm::ConstantVector *CV = llvm::dyn_cast<llvm::ConstantVector>(Vec)) {
            unsigned N = CV->getType()->getNumElements();
            bool isTailPoison = true;
            unsigned EltIdx = 0;

            for (unsigned i = 1; i < N; i++) {
                auto E = CV->getAggregateElement(i);
                if (!llvm::isa<llvm::PoisonValue>(E) && !llvm::isa<llvm::UndefValue>(E)) {
                    isTailPoison = false;
                    break;
                }
            }

            if (isTailPoison) {
                (!Op1 ? Op1 : Op2) = CV->getAggregateElement(EltIdx);
                Assert(Op1 && Op2);

                llvm::Type *VecType = Vec->getType();
                llvm::Value *PV = llvm::PoisonValue::get(VecType);
                llvm::IRBuilder<> Builder(inst);

                llvm::Value *ScalarBinOp = Builder.CreateBinOp(Opc, Op1, Op2);
                llvm::Value *newVec = Builder.CreateInsertElement(PV, ScalarBinOp, (uint64_t)0);
                return Builder.CreateShuffleVector(newVec, PV, OutZeroMask);
            }
        }
    }
    return nullptr;
}

// X86 instruction selection can fold each scalar extension into an index load.
static bool lScalarizeAddressExtracts(llvm::Instruction &inst, const llvm::TargetTransformInfo &tti) {
    auto *vecType = llvm::dyn_cast<llvm::FixedVectorType>(inst.getType());
    auto *extension = llvm::dyn_cast<llvm::CastInst>(&inst);
    if (!vecType || !vecType->getElementType()->isIntegerTy(64) ||
        !llvm::isa_and_nonnull<llvm::ZExtInst, llvm::SExtInst>(extension) || inst.use_empty()) {
        return false;
    }

    auto *load = llvm::dyn_cast<llvm::LoadInst>(inst.getOperand(0));
    if (!load || !load->isSimple() || !load->hasOneUse() || load->getParent() != inst.getParent()) {
        return false;
    }
    auto *sourceType = llvm::cast<llvm::FixedVectorType>(load->getType());
    llvm::Type *elementType = sourceType->getElementType();
    if (!elementType->isIntegerTy(8) && !elementType->isIntegerTy(16) && !elementType->isIntegerTy(32)) {
        return false;
    }

    using TTI = llvm::TargetTransformInfo;
    constexpr auto costKind = TTI::TCK_RecipThroughput;
    const auto loadCost = [&](llvm::Type *type, llvm::Align align) {
        return tti.getMemoryOpCost(llvm::Instruction::Load, type, align, load->getPointerAddressSpace(), costKind);
    };
    auto vectorCost =
        loadCost(sourceType, load->getAlign()) +
        tti.getCastInstrCost(inst.getOpcode(), vecType, sourceType, TTI::CastContextHint::Normal, costKind, &inst);
    for (llvm::User *user : inst.users()) {
        auto *extract = llvm::dyn_cast<llvm::ExtractElementInst>(user);
        auto *lane = extract ? llvm::dyn_cast<llvm::ConstantInt>(extract->getIndexOperand()) : nullptr;
        if (!lane || lane->getValue().uge(vecType->getNumElements()) || extract->getParent() != inst.getParent() ||
            extract->use_empty() ||
            !llvm::all_of(extract->users(), [](llvm::User *use) {
                const auto *gep = llvm::dyn_cast<llvm::GetElementPtrInst>(use);
                return gep && !gep->getType()->isVectorTy();
            })) {
            return false;
        }
        vectorCost +=
            tti.getVectorInstrCost(llvm::Instruction::ExtractElement, vecType, costKind, lane->getZExtValue());
    }
    auto scalarCost = inst.getNumUses() * loadCost(elementType, llvm::Align(1));
    if (!vectorCost.isValid() || !scalarCost.isValid() || scalarCost >= vectorCost) {
        return false;
    }

    for (llvm::User *user : llvm::make_early_inc_range(inst.users())) {
        auto *extract = llvm::cast<llvm::ExtractElementInst>(user);
        llvm::IRBuilder<> builder(extract);
        auto *lane = builder.CreateExtractElement(load, extract->getIndexOperand());
        auto *offset = llvm::CastInst::Create(extension->getOpcode(), lane, extract->getType(), "",
                                              ISPC_INSERTION_POINT_INSTRUCTION(extract));
        offset->copyIRFlags(&inst);
        extract->replaceAllUsesWith(offset);
        extract->eraseFromParent();
    }
    return true;
}

static bool lMatchAndReplace(llvm::BasicBlock &bb, const llvm::TargetTransformInfo *tti) {
    DEBUG_START_BB("ScalarizePass");

    bool modifiedAny = false;

    for (auto iter = bb.begin(); iter != bb.end();) {
        llvm::Instruction *inst = &*iter;
        if (tti && lScalarizeAddressExtracts(*inst, *tti)) {
            iter = inst->eraseFromParent();
            modifiedAny = true;
            continue;
        }
        ++iter;

        llvm::Value *newValue = lMatchAndScalarize(inst);
        if (newValue != nullptr) {
            inst->replaceAllUsesWith(newValue);
            llvm::RecursivelyDeleteTriviallyDeadInstructions(inst);
            modifiedAny = true;
        }
    }

    DEBUG_END_BB("ScalarizePass");

    return modifiedAny;
}

llvm::PreservedAnalyses ScalarizePass::run(llvm::Function &F, llvm::FunctionAnalysisManager &FAM) {
    llvm::TimeTraceScope FuncScope("ScalarizePass::run", F.getName());

    bool modifiedAny = false;
    const auto *tti = g->target->getArch() == Arch::x86_64 ? &FAM.getResult<llvm::TargetIRAnalysis>(F) : nullptr;
    for (llvm::BasicBlock &BB : F) {
        modifiedAny |= lMatchAndReplace(BB, tti);
    }
    if (!modifiedAny) {
        // No changes, all analyses are preserved.
        return llvm::PreservedAnalyses::all();
    }

    llvm::PreservedAnalyses PA;
    PA.preserveSet<llvm::CFGAnalyses>();
    return PA;
}

} // namespace ispc
