import 'dart:typed_data';

import 'byte_code_builder.dart';
import 'executor.dart';
import 'functions.dart';
import 'instruction.dart';
import 'module.dart';
import 'token.dart';

class ScriptReachability(
  final ScriptModule module,
  final bool forceGlobalWrites,
) {
  final strings = <String>{};
  final functions = <String>{};
  final globals = <int>{};
  final pendingGlobalStatements = <int, List<AstNode>>{};

  // data + lengths
  final data = <AstNode, int>{};
}

abstract class AstNode {
  bool isEmpty() => false;
  bool isBoolean() => false;
  bool isReturn() => false;
  bool isConstant();

  bool isPure();
  bool hasSideEffects() => !isPure();
  ExecutionValue? evaluate(ExecutionContext context) =>
      throw UnsupportedError('Should not be invoked');

  int constantValue();
  void addInstructions(ScriptByteCodeBuilder builder);

  void mark(ScriptReachability context) {}

  Uint8List getData() => throw UnsupportedError('Internal error');

  bool canUseAsPureParameter(ExecutionContext context) => isConstant();

  AstNode simplify() {
    if (isConstant()) {
      return IntValueAstNode(constantValue());
    }
    return this;
  }

  bool isEquivalentConstant(AstNode? other) {
    if (other == null) return false;

    final self = this;
    if (self is StringValueAstNode) {
      return other is StringValueAstNode && self.value == other.value;
    } else if (self.isConstant() && other.isConstant()) {
      return self.constantValue() == other.constantValue();
    }
    return false;
  }

  static const maximumEvaluationLoopCount = 32;
}

class StringValueAstNode(final String value) extends AstNode {
  // Do NOT mark this as constant, otherwise integer folding instructions
  // will be attempted.
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => true;

  @override
  bool canUseAsPureParameter(ExecutionContext context) => true;

  @override
  ExecutionValue? evaluate(ExecutionContext context) =>
      ExecutionValue.string(value);

  @override
  void mark(ScriptReachability context) {
    context.strings.add(value);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    builder.strings.add(value);
    builder.addInstruction(PushStringValueInstruction(value));
  }
}

class HalfWordListAstNode(final List<AstNode> values) extends AstNode {
  // Do NOT mark this as constant, otherwise integer folding instructions
  // will be attempted.
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  ExecutionValue? evaluate(ExecutionContext context) =>
      throw UnsupportedError('Should not be invoked');

  @override
  void mark(ScriptReachability context) {
    for (final e in values) {
      e.mark(context);
    }
    context.data[this] = values.length * 2;
  }

  @override
  Uint8List getData() => bytes;

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    final bytesBuilder = BytesBuilder();
    for (final e in values) {
      if (e.isConstant()) {
        final v = e.constantValue();
        bytesBuilder.addByte(v & 0xff);
        bytesBuilder.addByte(v >> 8);
      } else if (e is PushFunctionAddress || e is StringValueAstNode) {
        bytesBuilder.addByte(0xff);
        bytesBuilder.addByte(0xff);
      } else {
        throw UnsupportedError('Internal error');
      }
    }
    bytes = bytesBuilder.toBytes();

    var offset = 0;
    for (final e in values) {
      if (!e.isConstant()) {
        if (e is PushFunctionAddress) {
          builder.addInstruction(
            SetHalfWordFunctionDataValueInstruction(
              value: bytes,
              valueOffset: offset,
              functionName: e.name,
            ),
          );
        } else if (e is StringValueAstNode) {
          builder.addInstruction(
            SetHalfWordStringValueInstruction(
              value: bytes,
              valueOffset: offset,
              stringValue: e.value,
            ),
          );
        } else {
          throw UnsupportedError('Internal error');
        }
      }
      offset += 2;
    }

    builder.addInstruction(PushDataValueInstruction(this));
  }

  late Uint8List bytes;

  @override
  String toString() {
    final result = <String>[];
    for (final e in values) {
      if (e.isConstant()) {
        result.add('${e.constantValue()}');
      } else if (e is PushFunctionAddress) {
        result.add('@${e.name}');
      }
    }
    return '[${result.join(', ')}]';
  }
}

class ReadByteIndexAstNode(final AstNode byteValue, final AstNode index)
    extends AstNode {
  // Do NOT mark this as constant, otherwise integer folding instructions
  // will be attempted.
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => byteValue.isPure() && index.isPure();

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    final byteValue = this.byteValue.evaluate(context);
    if (byteValue == null || !byteValue.isString()) {
      context.state = .error;
      return null;
    }

    final index = this.index.evaluate(context);
    if (index == null || !index.isInt()) {
      context.state = .error;
      return null;
    }

    final indexValue = index.intValue;
    final stringValue = byteValue.stringValue!;
    if (indexValue < 0 || indexValue >= stringValue.length) {
      context.state = .error;
      return null;
    }
    if (indexValue == stringValue.length - 1) {
      return ExecutionValue.zero;
    }

    return ExecutionValue.int(stringValue.codeUnitAt(indexValue + 1));
  }

  @override
  void mark(ScriptReachability context) {
    byteValue.mark(context);
    index.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    byteValue.addInstructions(builder);
    index.addInstructions(builder);

    builder.addInstruction(OperatorInstruction(.readByteIndex));
  }
}

class WriteByteIndexAstNode(
  final AstNode byteValue,
  final AstNode index,
  final AstNode value,
) extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  bool hasSideEffects() => value.hasSideEffects() || index.hasSideEffects();

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    context.state = .error;
    return null;
  }

  @override
  void mark(ScriptReachability context) {
    byteValue.mark(context);
    index.mark(context);
    value.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    byteValue.addInstructions(builder);
    index.addInstructions(builder);
    value.addInstructions(builder);

    builder.addInstruction(WriteByteIndexInstruction());
  }
}

class ReadHalfWordIndexAstNode(final AstNode value, final AstNode index)
    extends AstNode {
  // Do NOT mark this as constant, otherwise integer folding instructions
  // will be attempted.
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  bool hasSideEffects() => value.hasSideEffects() || index.hasSideEffects();

  @override
  void mark(ScriptReachability context) {
    value.mark(context);
    index.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    value.addInstructions(builder);
    index.addInstructions(builder);

    builder.addInstruction(OperatorInstruction(.readHalfWordIndex));
  }
}

class WriteHalfWordIndexAstNode(
  final AstNode halfWordValue,
  final AstNode index,
  final AstNode value,
) extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    context.state = .error;
    return null;
  }

  @override
  void mark(ScriptReachability context) {
    halfWordValue.mark(context);
    index.mark(context);
    value.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    halfWordValue.addInstructions(builder);
    index.addInstructions(builder);
    value.addInstructions(builder);

    builder.addInstruction(WriteHalfWordIndexInstruction());
  }
}

class ReadWordIndexAstNode(final AstNode value, final AstNode index)
    extends AstNode {
  // Do NOT mark this as constant, otherwise integer folding instructions
  // will be attempted.
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  bool hasSideEffects() => value.hasSideEffects() || index.hasSideEffects();

  @override
  void mark(ScriptReachability context) {
    value.mark(context);
    index.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    value.addInstructions(builder);
    index.addInstructions(builder);

    builder.addInstruction(OperatorInstruction(.readWordIndex));
  }
}

class WriteWordIndexAstNode(
  final AstNode wordValue,
  final AstNode index,
  final AstNode value,
) extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    context.state = .error;
    return null;
  }

  @override
  void mark(ScriptReachability context) {
    wordValue.mark(context);
    index.mark(context);
    value.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    wordValue.addInstructions(builder);
    index.addInstructions(builder);
    value.addInstructions(builder);

    builder.addInstruction(WriteWordIndexInstruction());
  }
}

class IntValueAstNode(final int value) extends AstNode {
  @override
  bool isConstant() => true;

  @override
  int constantValue() => value;

  @override
  bool isPure() => true;

  @override
  bool isBoolean() => value == 0 || value == 1;

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    return ExecutionValue.int(value);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    builder.addInstruction(PushIntValueInstruction(value));
  }

  @override
  AstNode simplify() {
    return this;
  }
}

abstract class UnaryOperatorAstNode(final AstNode statement) extends AstNode {
  @override
  bool isConstant() => statement.isConstant();

  @override
  bool isPure() => statement.isPure();

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    final value = statement.evaluate(context);
    if (value == null) {
      context.state = .error;
      return null;
    }

    return evaluateUnaryOp(value);
  }

  ExecutionValue? evaluateUnaryOp(ExecutionValue a);

  @override
  int constantValue() => -statement.constantValue();

  @override
  void mark(ScriptReachability context) {
    statement.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (isConstant()) {
      builder.addInstruction(PushIntValueInstruction(constantValue()));
      return;
    }
    statement.addInstructions(builder);
    builder.addInstruction(OperatorInstruction(opcode));
  }

  ScriptOperatorOpcode get opcode;
}

class NotAstNode extends UnaryOperatorAstNode {
  NotAstNode(super.statement);

  @override
  bool isBoolean() => true;

  @override
  int constantValue() => statement.constantValue() == 0 ? 1 : 0;

  @override
  ExecutionValue? evaluateUnaryOp(ExecutionValue a) {
    if (!a.isInt()) return null;
    return ExecutionValue.int(a.intValue == 0 ? 1 : 0);
  }

  @override
  ScriptOperatorOpcode get opcode => .not;
}

class NegateAstNode extends UnaryOperatorAstNode {
  NegateAstNode(super.statement);

  @override
  int constantValue() => -statement.constantValue();

  @override
  ExecutionValue? evaluateUnaryOp(ExecutionValue a) {
    if (!a.isInt()) return null;
    return ExecutionValue.int(-a.intValue);
  }

  @override
  ScriptOperatorOpcode get opcode => .negative;
}

class BitwiseNotAstNode(final AstNode expression) extends AstNode {
  @override
  bool isConstant() => expression.isConstant();

  @override
  int constantValue() => ~expression.constantValue();

  @override
  bool isPure() => expression.isPure();

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    final value = expression.evaluate(context);
    if (value == null || !value.isInt()) {
      context.state = .error;
      return null;
    }

    return ExecutionValue.int(~value.intValue);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (isConstant()) {
      builder.addInstruction(PushIntValueInstruction(constantValue()));
      return;
    }
    expression.addInstructions(builder);
    builder.addInstruction(OperatorInstruction(.negative));
    builder.addInstruction(OperatorInstruction(.decrement));
  }
}

abstract class BinaryOperatorAstNode(
  final AstNode statementA,
  final AstNode statementB,
) extends AstNode {
  @override
  bool isConstant() => statementA.isConstant() && statementB.isConstant();

  @override
  bool isPure() => statementA.isPure() && statementB.isPure();

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    final a = statementA.evaluate(context);
    if (a == null) {
      context.state = .error;
      return null;
    }

    final b = statementB.evaluate(context);
    if (b == null) {
      context.state = .error;
      return null;
    }
    return evaluateBinaryOp(a, b);
  }

  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b);

  @override
  void mark(ScriptReachability context) {
    statementA.mark(context);
    statementB.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    statementA.addInstructions(builder);
    statementB.addInstructions(builder);
    builder.addInstruction(OperatorInstruction(opcode));
  }

  ScriptOperatorOpcode get opcode;
}

enum TermMode { add, subtract }

class const Term(final TermMode mode, final AstNode statement);

class TermsAstNode extends AstNode {
  @override
  bool isConstant() => terms.every((e) => e.statement.isConstant());

  @override
  void mark(ScriptReachability context) {
    for (final term in terms) {
      term.statement.mark(context);
    }
  }

  @override
  int constantValue() {
    var result = 0;
    for (final term in terms) {
      if (!term.statement.isConstant()) {
        continue;
      }
      final value = term.statement.constantValue();
      switch (term.mode) {
        case .add:
          result += value;
          break;
        case .subtract:
          result -= value;
          break;
      }
    }
    return result;
  }

  @override
  bool isPure() => terms.every((e) => e.statement.isPure());

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    ExecutionValue? result = ExecutionValue.zero;
    for (final term in terms) {
      final value = term.statement.evaluate(context);
      if (value == null || result == null || context.state != .running) {
        context.state = .error;
        return null;
      }
      switch (term.mode) {
        case .add:
          result += value;
          break;
        case .subtract:
          result -= value;
          break;
      }
    }
    return result;
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    var constantsSum = constantValue();
    if (isConstant()) {
      builder.addInstruction(PushIntValueInstruction(constantsSum));
      return;
    }

    var isFirst = true;

    for (final term in terms) {
      if (term.statement.isConstant()) {
        // Already tallied into constantsSum
        continue;
      }
      switch (term.mode) {
        case .add:
          term.statement.addInstructions(builder);
          if (isFirst) {
            isFirst = false;
          } else {
            builder.addInstruction(OperatorInstruction(.add));
          }
          break;
        case .subtract:
          if (isFirst) {
            isFirst = false;
            if (constantsSum == 0) {
              term.statement.addInstructions(builder);
              builder.addInstruction(OperatorInstruction(.negative));
            } else {
              builder.addInstruction(PushIntValueInstruction(constantsSum));
              constantsSum = 0;
              term.statement.addInstructions(builder);
              builder.addInstruction(OperatorInstruction(.subtract));
            }
          } else {
            term.statement.addInstructions(builder);
            builder.addInstruction(OperatorInstruction(.subtract));
          }
      }
    }
    switch (constantsSum) {
      case 1:
        builder.addInstruction(OperatorInstruction(.increment));
        break;
      case -1:
        builder.addInstruction(OperatorInstruction(.decrement));
        break;
      case 0:
        break;
      default:
        if (constantsSum < 0) {
          // The bytecode format has a bias towards positive numbers,
          // so using a subtract operation can be slightly smaller size.
          builder.addInstruction(PushIntValueInstruction(-constantsSum));
          builder.addInstruction(OperatorInstruction(.subtract));
        } else {
          builder.addInstruction(PushIntValueInstruction(constantsSum));
          builder.addInstruction(OperatorInstruction(.add));
        }
        break;
    }
  }

  final terms = <Term>[];
}

class MultiplyAstNode extends BinaryOperatorAstNode {
  MultiplyAstNode(super.statementA, super.statementB);

  @override
  bool isConstant() {
    if (statementA.isConstant()) {
      if (statementB.isConstant()) {
        return true;
      }

      return statementA.constantValue() == 0 && !statementB.hasSideEffects();
    }

    return statementB.isConstant() &&
        statementB.constantValue() == 0 &&
        !statementA.hasSideEffects();
  }

  @override
  int constantValue() {
    if (statementA.isConstant()) {
      if (statementB.isConstant()) {
        return statementA.constantValue() * statementB.constantValue();
      }
    }
    return 0;
  }

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return ExecutionValue.int(a.intValue * b.intValue);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (statementA.isConstant()) {
      if (addInstructionsConstantSpecialization(
        builder,
        statementA.constantValue(),
        statementB,
      )) {
        return;
      }
    } else if (statementB.isConstant()) {
      if (addInstructionsConstantSpecialization(
        builder,
        statementB.constantValue(),
        statementA,
      )) {
        return;
      }
    }

    statementA.addInstructions(builder);
    statementB.addInstructions(builder);
    builder.addInstruction(OperatorInstruction(opcode));
  }

  bool addInstructionsConstantSpecialization(
    ScriptByteCodeBuilder builder,
    int constant,
    AstNode other,
  ) {
    switch (constant) {
      case 0:
        if (other.hasSideEffects()) return false;
        builder.addInstruction(PushIntValueInstruction(0));
        return true;

      case 1:
        other.addInstructions(builder);
        return true;

      case -1:
        other.addInstructions(builder);
        builder.addInstruction(OperatorInstruction(.negative));
        return true;

      default:
        if (constant & (constant - 1) != 0) {
          return false;
        }
        final shift = countTrailingZeroBits(constant);
        other.addInstructions(builder);
        builder.addInstruction(PushIntValueInstruction(shift));
        builder.addInstruction(OperatorInstruction(.shiftLeft));
        return true;
    }
  }

  static int countTrailingZeroBits(int n) {
    if (n == 0) return 32;

    var count = 0;
    while ((n & 1) == 0) {
      n >>= 1;
      count++;
    }
    return count;
  }

  @override
  ScriptOperatorOpcode get opcode => .multiply;
}

class QuotientAstNode extends BinaryOperatorAstNode {
  QuotientAstNode(super.statementA, super.statementB);

  @override
  int constantValue() =>
      statementA.constantValue() ~/ statementB.constantValue();

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return ExecutionValue.int(a.intValue ~/ b.intValue);
  }

  @override
  ScriptOperatorOpcode get opcode => .quotient;
}

class RemainderAstNode extends BinaryOperatorAstNode {
  RemainderAstNode(super.statementA, super.statementB);

  @override
  int constantValue() =>
      statementA.constantValue().remainder(statementB.constantValue());

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return ExecutionValue.int(a.intValue.remainder(b.intValue));
  }

  @override
  ScriptOperatorOpcode get opcode => .remainder;
}

class BitwiseAndAstNode extends BinaryOperatorAstNode {
  BitwiseAndAstNode(super.statementA, super.statementB);

  @override
  int constantValue() =>
      statementA.constantValue() & statementB.constantValue();

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return ExecutionValue.int(a.intValue & b.intValue);
  }

  @override
  ScriptOperatorOpcode get opcode => .bitwiseAnd;
}

class BitwiseOrAstNode extends BinaryOperatorAstNode {
  BitwiseOrAstNode(super.statementA, super.statementB);

  @override
  int constantValue() =>
      statementA.constantValue() | statementB.constantValue();

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return ExecutionValue.int(a.intValue | b.intValue);
  }

  @override
  ScriptOperatorOpcode get opcode => .bitwiseOr;
}

class BitwiseXorAstNode extends BinaryOperatorAstNode {
  BitwiseXorAstNode(super.statementA, super.statementB);

  @override
  int constantValue() =>
      statementA.constantValue() ^ statementB.constantValue();

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return ExecutionValue.int(a.intValue ^ b.intValue);
  }

  @override
  ScriptOperatorOpcode get opcode => .bitwiseXor;
}

class BitShiftLeftAstNode extends BinaryOperatorAstNode {
  BitShiftLeftAstNode(super.statementA, super.statementB);

  @override
  int constantValue() =>
      statementA.constantValue() << statementB.constantValue();

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return ExecutionValue.int(a.intValue << b.intValue);
  }

  @override
  ScriptOperatorOpcode get opcode => .shiftLeft;
}

class ArithmeticBitShiftRightAstNode extends BinaryOperatorAstNode {
  ArithmeticBitShiftRightAstNode(super.statementA, super.statementB);

  @override
  int constantValue() =>
      statementA.constantValue() >> statementB.constantValue();

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return ExecutionValue.int(a.intValue >> b.intValue);
  }

  @override
  ScriptOperatorOpcode get opcode => .arithmeticShiftRight;
}

class LogicalBitShiftRightAstNode extends BinaryOperatorAstNode {
  LogicalBitShiftRightAstNode(super.statementA, super.statementB);

  @override
  int constantValue() =>
      statementA.constantValue() >>> statementB.constantValue();

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return ExecutionValue.int(a.intValue >>> b.intValue);
  }

  @override
  ScriptOperatorOpcode get opcode => .logicalShiftRight;
}

class LogicalAndAstNode extends BinaryOperatorAstNode {
  LogicalAndAstNode(super.statementA, super.statementB);

  @override
  bool isBoolean() => true;

  @override
  bool isConstant() {
    if (statementA.isConstant()) {
      if (statementA.constantValue() == 0) {
        return true;
      }
      return statementB.isConstant();
    }
    return false;
  }

  @override
  int constantValue() {
    if (statementA.constantValue() == 0) {
      return 0;
    }
    return statementB.constantValue() != 0 ? 1 : 0;
  }

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    // OK to do full evaluation here if there are no side effects.
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return a.intValue != 0 && b.intValue != 0
        ? ExecutionValue.one
        : ExecutionValue.zero;
  }

  @override
  ScriptOperatorOpcode get opcode => .logicalAnd;
}

class LogicalOrAstNode extends BinaryOperatorAstNode {
  LogicalOrAstNode(super.statementA, super.statementB);

  @override
  bool isBoolean() => true;

  @override
  bool isConstant() {
    if (statementA.isConstant()) {
      if (statementA.constantValue() != 0) {
        return true;
      }
      return statementB.isConstant();
    }
    return false;
  }

  @override
  int constantValue() {
    if (statementA.constantValue() != 0) {
      return 1;
    }
    return statementB.constantValue() != 0 ? 1 : 0;
  }

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    // OK to do full evaluation here if there are no side effects.
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return a.intValue != 0 || b.intValue != 0
        ? ExecutionValue.one
        : ExecutionValue.zero;
  }

  @override
  ScriptOperatorOpcode get opcode => .logicalOr;
}

class EqualsAstNode extends BinaryOperatorAstNode {
  EqualsAstNode(super.statementA, super.statementB);

  @override
  bool isBoolean() => true;

  @override
  int constantValue() {
    return statementA.constantValue() == statementB.constantValue() ? 1 : 0;
  }

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return a.intValue == b.intValue ? ExecutionValue.one : ExecutionValue.zero;
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (statementA.isConstant() && statementA.constantValue() == 0) {
      statementB.addInstructions(builder);
      builder.addInstruction(OperatorInstruction(.not));
    } else if (statementB.isConstant() && statementB.constantValue() == 0) {
      statementA.addInstructions(builder);
      builder.addInstruction(OperatorInstruction(.not));
    } else {
      super.addInstructions(builder);
    }
  }

  @override
  ScriptOperatorOpcode get opcode => .equals;
}

class NotEqualsAstNode extends BinaryOperatorAstNode {
  NotEqualsAstNode(super.statementA, super.statementB);

  @override
  bool isBoolean() => true;

  @override
  int constantValue() {
    return statementA.constantValue() != statementB.constantValue() ? 1 : 0;
  }

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return a.intValue != b.intValue ? ExecutionValue.one : ExecutionValue.zero;
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (statementA.isConstant() && statementA.constantValue() == 0) {
      statementB.addInstructions(builder);
      builder.addInstruction(OperatorInstruction(.not));
      builder.addInstruction(OperatorInstruction(.not));
    } else if (statementB.isConstant() && statementB.constantValue() == 0) {
      statementA.addInstructions(builder);
      builder.addInstruction(OperatorInstruction(.not));
      builder.addInstruction(OperatorInstruction(.not));
    } else {
      super.addInstructions(builder);
    }
  }

  @override
  ScriptOperatorOpcode get opcode => .notEquals;
}

class LessThanAstNode extends BinaryOperatorAstNode {
  LessThanAstNode(super.statementA, super.statementB);

  @override
  bool isBoolean() => true;

  @override
  int constantValue() {
    return statementA.constantValue() < statementB.constantValue() ? 1 : 0;
  }

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return a.intValue < b.intValue ? ExecutionValue.one : ExecutionValue.zero;
  }

  @override
  ScriptOperatorOpcode get opcode => .lessThan;
}

class LessThanOrEqualToAstNode extends BinaryOperatorAstNode {
  LessThanOrEqualToAstNode(super.statementA, super.statementB);

  @override
  bool isBoolean() => true;

  @override
  int constantValue() {
    return statementA.constantValue() <= statementB.constantValue() ? 1 : 0;
  }

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return a.intValue <= b.intValue ? ExecutionValue.one : ExecutionValue.zero;
  }

  @override
  ScriptOperatorOpcode get opcode => .lessThanOrEqualTo;
}

class GreaterThanAstNode extends BinaryOperatorAstNode {
  GreaterThanAstNode(super.statementA, super.statementB);

  @override
  bool isBoolean() => true;

  @override
  int constantValue() {
    return statementA.constantValue() > statementB.constantValue() ? 1 : 0;
  }

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return a.intValue > b.intValue ? ExecutionValue.one : ExecutionValue.zero;
  }

  @override
  ScriptOperatorOpcode get opcode => .greaterThan;
}

class GreaterThanOrEqualToAstNode extends BinaryOperatorAstNode {
  GreaterThanOrEqualToAstNode(super.statementA, super.statementB);

  @override
  bool isBoolean() => true;

  @override
  int constantValue() {
    return statementA.constantValue() >= statementB.constantValue() ? 1 : 0;
  }

  @override
  ExecutionValue? evaluateBinaryOp(ExecutionValue a, ExecutionValue b) {
    if (!a.isInt() || !b.isInt()) {
      return null;
    }
    return a.intValue >= b.intValue ? ExecutionValue.one : ExecutionValue.zero;
  }

  @override
  ScriptOperatorOpcode get opcode => .greaterThanOrEqualTo;
}

class NopAstNode extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => true;

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    return null;
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {}
}

class ForStatementAstNode({
  final AstNode? initialization,
  required final AstNode? condition,
  final AstNode? update,
  required final AstNode body,
}) extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() =>
      (initialization?.isPure() ?? true) &&
      (condition?.isPure() ?? true) &&
      (update?.isPure() ?? true) & body.isPure();

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    initialization?.evaluate(context);
    if (context.state != .running) {
      return null;
    }
    for (
      var loopCount = 0;
      loopCount < AstNode.maximumEvaluationLoopCount;
      ++loopCount
    ) {
      final condition = this.condition;
      if (condition != null) {
        final conditionValue = condition.evaluate(context);
        if (conditionValue == null) {
          context.state = .error;
          return null;
        }
        if (conditionValue.isFalse()) {
          return null;
        }
      }

      final value = body.evaluate(context);
      if (value != null) {
        throw UnsupportedError('Internal error');
      }
      switch (context.state) {
        case .running:
          break;
        case .finished:
          return null;
        case .timeout:
          return null;
        case .error:
          return null;
        case .doBreak:
          context.state = .running;
          return null;
        case .doContinue:
          context.state = .running;
          break;
      }

      final updateValue = update?.evaluate(context);
      if (updateValue != null) {
        context.state = .error;
        return null;
      }
    }

    context.state = .timeout;
    return null;
  }

  @override
  void mark(ScriptReachability context) {
    initialization?.mark(context);
    final condition = this.condition;
    if (condition == null) {
      update?.mark(context);
      body.mark(context);
    } else {
      condition.mark(context);
      if (!condition.isConstant() || condition.constantValue() != 0) {
        update?.mark(context);
        body.mark(context);
      }
    }
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    // Layout is:
    //   initialization:
    //  condition:
    //   condition -> end
    //   body
    //   update
    //   jmp condition
    //  end:

    initialization?.addInstructions(builder);
    final condition = this.condition;

    if (condition != null &&
        condition.isConstant() &&
        condition.constantValue() == 0) {
      return;
    }

    final originalContinueTargets = builder.continueTargets;
    final originalBreakTargets = builder.breakTargets;
    final continueTargets = <NopInstruction>[];
    final breakTargets = <NopInstruction>[];
    builder.continueTargets = continueTargets;
    builder.breakTargets = breakTargets;

    final jumpToConditionInstruction = JumpInstruction();
    builder.addInstruction(jumpToConditionInstruction.target);

    if (condition != null &&
        !(condition.isConstant() && condition.constantValue() != 0)) {
      condition.addInstructions(builder);

      final lastInstruction = builder.instructions.last;
      late final JumpInstructionBase jumpToEndInstruction;
      if (lastInstruction is OperatorInstruction &&
          lastInstruction.operator == .not) {
        builder.instructions.removeLast();
        jumpToEndInstruction = JumpIfNotZeroInstruction();
      } else {
        jumpToEndInstruction = JumpIfZeroInstruction();
      }
      builder.addInstruction(jumpToEndInstruction);
      breakTargets.add(jumpToEndInstruction.target);
    }

    body.addInstructions(builder);
    for (final continueTarget in continueTargets) {
      builder.addInstruction(continueTarget);
    }
    update?.addInstructions(builder);
    builder.addInstruction(jumpToConditionInstruction);
    for (final endTarget in breakTargets) {
      builder.addInstruction(endTarget);
    }
    builder.continueTargets = originalContinueTargets;
    builder.breakTargets = originalBreakTargets;
  }
}

class DoWhileStatementAstNode({
  required final AstNode body,
  required final AstNode condition,
}) extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => body.isPure() && condition.isPure();

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    if (context.state != .running) {
      return null;
    }
    for (
      var loopCount = 0;
      loopCount < AstNode.maximumEvaluationLoopCount;
      ++loopCount
    ) {
      final value = body.evaluate(context);
      if (value != null) {
        throw UnsupportedError('Internal error');
      }
      switch (context.state) {
        case .running:
          break;
        case .finished:
          return null;
        case .timeout:
          return null;
        case .error:
          return null;
        case .doBreak:
          context.state = .running;
          return null;
        case .doContinue:
          context.state = .running;
          break;
      }

      final conditionValue = condition.evaluate(context);
      if (conditionValue == null) {
        context.state = .error;
        return null;
      }
      if (conditionValue.isFalse()) {
        return null;
      }
    }

    context.state = .timeout;
    return null;
  }

  @override
  void mark(ScriptReachability context) {
    body.mark(context);
    condition.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    // Layout is:
    //  start:
    //   body
    //   condition -> start

    final originalContinueTargets = builder.continueTargets;
    final originalBreakTargets = builder.breakTargets;
    final continueTargets = <NopInstruction>[];
    final breakTargets = <NopInstruction>[];
    builder.continueTargets = continueTargets;
    builder.breakTargets = breakTargets;

    final startMarker = NopInstruction();
    builder.addInstruction(startMarker);
    body.addInstructions(builder);
    builder.continueTargets = originalContinueTargets;
    builder.breakTargets = originalBreakTargets;

    for (final endTarget in continueTargets) {
      builder.addInstruction(endTarget);
    }

    condition.addInstructions(builder);

    final lastInstruction = builder.instructions.last;
    late final JumpInstructionBase jumpToEndInstruction;
    if (lastInstruction is OperatorInstruction &&
        lastInstruction.operator == .not) {
      builder.instructions.removeLast();
      jumpToEndInstruction = JumpIfZeroInstruction();
    } else {
      jumpToEndInstruction = JumpIfNotZeroInstruction();
    }
    builder.addInstruction(jumpToEndInstruction);
    startMarker.insertAfter(jumpToEndInstruction.target);

    for (final endTarget in breakTargets) {
      builder.addInstruction(endTarget);
    }
  }
}

class IfStatementAstNode({
  required final AstNode condition,
  required final AstNode whenTrue,
  final AstNode? whenFalse,
  final bool isBooleanExpression = false,
}) extends AstNode {
  @override
  bool isBoolean() => isBooleanExpression;

  @override
  bool isPure() {
    if (condition.isConstant()) {
      final value = condition.constantValue();
      if (value != 0) return whenTrue.isPure();
      return whenFalse?.isPure() ?? true;
    }

    return condition.isPure() &&
        whenTrue.isPure() &&
        (whenFalse?.isPure() ?? true);
  }

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    final conditionValue = condition.evaluate(context);
    if (conditionValue == null) {
      context.state = .error;
      return null;
    }
    if (conditionValue.isTrue()) {
      return whenTrue.evaluate(context);
    } else {
      return whenFalse?.evaluate(context);
    }
  }

  @override
  bool isEmpty() {
    if (!condition.isConstant()) {
      return false;
    }
    if (condition.constantValue() != 0) {
      return whenTrue.isEmpty();
    } else {
      return whenFalse?.isEmpty() ?? true;
    }
  }

  @override
  bool isReturn() {
    if (!condition.isConstant()) {
      return false;
    }
    if (condition.constantValue() != 0) {
      return whenTrue.isReturn();
    } else {
      return whenFalse?.isReturn() ?? false;
    }
  }

  @override
  bool isConstant() => condition.isConstant()
      ? condition.constantValue() != 0
            ? whenTrue.isConstant()
            : (whenFalse?.isConstant() ?? false)
      : false;

  @override
  int constantValue() => condition.constantValue() != 0
      ? whenTrue.constantValue()
      : whenFalse!.constantValue();

  @override
  void mark(ScriptReachability context) {
    if (condition.isConstant()) {
      if (condition.constantValue() != 0) {
        whenTrue.mark(context);
      } else {
        whenFalse?.mark(context);
      }
    } else {
      condition.mark(context);
      whenTrue.mark(context);
      whenFalse?.mark(context);
    }
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (condition.isConstant()) {
      if (condition.constantValue() != 0) {
        whenTrue.addInstructions(builder);
      } else {
        whenFalse?.addInstructions(builder);
      }
      return;
    }

    condition.addInstructions(builder);

    final lastInstruction = builder.instructions.last;
    late final JumpInstructionBase jumpInstruction;
    if (lastInstruction is OperatorInstruction &&
        lastInstruction.operator == .not) {
      builder.instructions.removeLast();
      jumpInstruction = JumpIfNotZeroInstruction();
    } else {
      jumpInstruction = JumpIfZeroInstruction();
    }

    final elseNop = jumpInstruction.target;
    builder.addInstruction(jumpInstruction);
    whenTrue.addInstructions(builder);

    final localWhenFalse = whenFalse;
    if (localWhenFalse != null) {
      final jumpInstruction = JumpInstruction();
      final endNop = jumpInstruction.target;
      builder.addInstruction(jumpInstruction);
      builder.addInstruction(elseNop);
      localWhenFalse.addInstructions(builder);
      builder.addInstruction(endNop);
    } else {
      builder.addInstruction(elseNop);
    }
  }
}

class BreakStatementAstNode extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => true;

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    context.state = .doBreak;
    return null;
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    final targets = builder.breakTargets;
    if (targets == null) {
      throw const FormatException('No target for break statement');
    }
    final jumpInstruction = JumpInstruction();
    builder.addInstruction(jumpInstruction);
    targets.add(jumpInstruction.target);
  }
}

class ContinueStatementAstNode extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => true;

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    context.state = .doContinue;
    return null;
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    final targets = builder.continueTargets;
    if (targets == null) {
      throw const FormatException('No target for continue statement');
    }
    final jumpInstruction = JumpInstruction();
    builder.addInstruction(jumpInstruction);
    targets.add(jumpInstruction.target);
  }
}

class StatementListAstNode extends AstNode {
  @override
  bool isEmpty() {
    for (final statement in statements) {
      if (!statement.isEmpty()) return false;
    }
    return true;
  }

  @override
  bool isReturn() {
    for (final statement in statements) {
      if (statement.isReturn()) return true;
      if (!statement.isEmpty()) return false;
    }
    return false;
  }

  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => statements.every((e) => e.isPure());

  @override
  bool hasSideEffects() => statements.any((e) => e.hasSideEffects());

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    for (final statement in statements) {
      final value = statement.evaluate(context);
      if (value != null) {
        throw UnsupportedError('Internal error');
      }
      if (context.state != .running) {
        return null;
      }
    }
    return null;
  }

  @override
  void mark(ScriptReachability context) {
    for (final statement in statements) {
      statement.mark(context);
      if (statement.isReturn()) break;
    }
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    for (final statement in statements) {
      statement.addInstructions(builder);
      if (statement.isReturn()) break;
    }
  }

  final statements = <AstNode>[];

  void add(AstNode statement) => statements.add(statement);
}

class LoadGlobalValueArrayAstNode(final ScriptGlobal global) extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  bool hasSideEffects() => false;

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    throw Exception('Global value array ${global.name} must be indexed');
  }
}

class LoadLocalValueArrayAstNode(final ScriptLocalVariable local)
    extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => throw UnsupportedError('Should not be invoked');

  @override
  bool hasSideEffects() => false;

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    return ExecutionValue.int(local.index);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    throw Exception('Local value array ${local.name} must be indexed');
  }
}

mixin IndexedValueMixin {
  static int calculateIndexOffset(AstNode indexExpression, int valueIndex) {
    if (indexExpression.isConstant()) {
      // Special cased code generation
      return 0;
    }

    if (indexExpression is! TermsAstNode) {
      return 0;
    }

    var offset = indexExpression.constantValue();
    if (offset == 0) {
      return 0;
    }

    final index = valueIndex + offset;
    if (index < 0 || index > 255) {
      return 0;
    }

    indexExpression.terms.removeWhere((e) => e.statement.isConstant());
    return offset;
  }
}

class LoadIndexedGlobalValueAstNode(
  final LoadGlobalValueArrayAstNode globalValue,
  final AstNode indexExpression,
) extends AstNode with IndexedValueMixin {
  this {
    globalIndexOffset = IndexedValueMixin.calculateIndexOffset(
      indexExpression,
      globalValue.global.index,
    );
  }

  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  bool hasSideEffects() => indexExpression.hasSideEffects();

  @override
  void mark(ScriptReachability context) {
    context.globals.add(globalValue.global.index);

    final pendingStatements =
        context.pendingGlobalStatements[globalValue.global.index];
    context.pendingGlobalStatements.remove(globalValue.global.index);
    if (pendingStatements != null) {
      for (final pendingStatement in pendingStatements) {
        pendingStatement.mark(context);
      }
    }

    indexExpression.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (indexExpression.isConstant()) {
      builder.addInstruction(
        LoadGlobalValueInstruction(
          globalValue.global.index + indexExpression.constantValue(),
        ),
      );
    } else {
      indexExpression.addInstructions(builder);
      builder.addInstruction(
        LoadIndexedGlobalValueInstruction(
          globalValue.global.index + globalIndexOffset,
        ),
      );
    }
  }

  int globalIndexOffset = 0;
}

class LoadIndexedLocalValueAstNode(
  final LoadLocalValueArrayAstNode localValue,
  final AstNode indexExpression,
) extends AstNode with IndexedValueMixin {
  this {
    localIndexOffset = IndexedValueMixin.calculateIndexOffset(
      indexExpression,
      localValue.local.index,
    );
  }

  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => indexExpression.isPure();

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    final index = indexExpression.evaluate(context);
    if (index == null || !index.isInt()) {
      context.state = .error;
      return null;
    }
    return context.locals[localValue.local.index + index.intValue];
  }

  @override
  void mark(ScriptReachability context) {
    indexExpression.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (indexExpression.isConstant()) {
      builder.addInstruction(
        LoadLocalValueInstruction(
          localValue.local.index + indexExpression.constantValue(),
        ),
      );
    } else {
      indexExpression.addInstructions(builder);
      builder.addInstruction(
        LoadIndexedLocalValueInstruction(
          localValue.local.index + localIndexOffset,
        ),
      );
    }
  }

  int localIndexOffset = 0;
}

class LoadValueAstNode({required final bool isGlobal, required final int index})
    extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => !isGlobal;

  @override
  bool hasSideEffects() => false;

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    return context.locals[index];
  }

  @override
  void mark(ScriptReachability context) {
    if (isGlobal) {
      context.globals.add(index);

      final pendingStatements = context.pendingGlobalStatements[index];
      context.pendingGlobalStatements.remove(index);
      if (pendingStatements != null) {
        for (final pendingStatement in pendingStatements) {
          pendingStatement.mark(context);
        }
      }
    }
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (isGlobal) {
      builder.addInstruction(LoadGlobalValueInstruction(index));
    } else {
      builder.addInstruction(LoadLocalValueInstruction(index));
    }
  }
}

class CallFunctionAstNode({
  required final Token token,
  required final bool usesValue,
  required final String name,
  required final List<AstNode> parameters,
}) extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  bool canUseAsPureParameter(ExecutionContext context) {
    updateEvaluation(context);
    return evaluationResult?.isInt() ?? false;
  }

  @override
  ExecutionValue? evaluate(ExecutionContext context) => evaluationResult;

  void updateEvaluation(ExecutionContext context) {
    if (hasEvaluated) return;
    hasEvaluated = true;

    if (context.scriptCallDepth > ExecutionContext.maxScriptCallDepth) {
      return;
    }

    final definition = context.module.functions[name];
    if (definition is! ScriptFunction) return;

    if (!definition.isPure()) return;
    if (!definition.hasReturnValue || !usesValue) return;

    context.scriptCallDepth++;

    if (parameters.every((e) => e.canUseAsPureParameter(context))) {
      var offset = 0;
      final localContext = ExecutionContext(
        definition.numberOfLocals,
        context.module,
      );
      localContext.scriptCallDepth = context.scriptCallDepth;
      for (final parameter in parameters) {
        localContext.locals[offset++] = parameter.evaluate(localContext)!;
      }
      evaluationResult = definition.evaluate(localContext);
    }

    context.scriptCallDepth--;
  }

  void _markParameters(ScriptReachability context) {
    for (final parameter in parameters) {
      parameter.mark(context);
    }
  }

  @override
  void mark(ScriptReachability context) {
    final definition = context.module.functions[name];
    switch (definition) {
      case InBuiltScriptFunction():
        _markParameters(context);
        break;

      case ScriptFunction():
        updateEvaluation(ExecutionContext(0, context.module));
        if (evaluationResult?.isInt() ?? false) {
          return;
        }

        _markParameters(context);

        context.functions.add(name);
        definition.mark(context);
        break;
    }
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    final definition = builder.module.functions[name];
    if (definition == null) {
      throw FormatException('No such function $name ${token.location()}');
    }
    if (definition.numberOfParameters != parameters.length) {
      throw FormatException(
        '$name (${token.location()}) expects ${definition.numberOfParameters} '
        'parameters but ${parameters.length} provided',
      );
    }
    if (usesValue && !definition.hasReturnValue) {
      throw FormatException(
        '$name (${token.location()}) does not return a value',
      );
    }

    if (definition is InBuiltScriptFunction) {
      for (final parameter in parameters) {
        parameter.addInstructions(builder);
      }

      builder.addInstruction(CallInBuiltFunctionInstruction(definition));
    } else if (definition is ScriptFunction) {
      // Special case inline when return is a global value
      if (usesValue &&
          definition.parameters.isEmpty &&
          definition.statements.statements.length == 1) {
        final inst = definition.statements.statements.first;
        if (inst is ReturnAstNode) {
          final expr = inst.expression;
          if (expr is IntValueAstNode ||
              (expr is LoadValueAstNode && expr.isGlobal)) {
            expr!.addInstructions(builder);
            return;
          }
        }
      }

      if (definition.isPure()) {
        if (!definition.hasReturnValue || !usesValue) return;

        if (evaluationResult?.isInt() ?? false) {
          builder.addInstruction(
            PushIntValueInstruction(evaluationResult!.intValue),
          );
          return;
        }
      }
      for (final parameter in parameters) {
        parameter.addInstructions(builder);
      }

      builder.addInstruction(CallFunctionInstruction(name));
    }

    if (!usesValue && definition.hasReturnValue) {
      builder.addInstruction(PopValueInstruction());
    }
  }

  var hasEvaluated = false;
  ExecutionValue? evaluationResult;
}

class PushFunctionAddress({
  required final Token token,
  required final String name,
}) extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  void mark(ScriptReachability context) {
    context.functions.add(name);

    final function = context.module.functions[name];
    if (function == null) return;
    if (function is! ScriptFunction) {
      throw FormatException(
        'Cannot use address of inbuilt function ${function.functionName} '
        'near $token',
      );
    }
    function.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    final definition = builder.module.functions[name];
    if (definition == null) {
      throw FormatException('No such function $name (${token.location()})');
    }
    builder.addInstruction(PushFunctionAddressInstruction(name));
  }
}

class StoreValueAstNode({
  required final bool isGlobal,
  required final int index,
  required final AstNode expression,
  required final bool isInitialization,
}) extends AstNode {
  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => !isGlobal && expression.isPure();

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    assert(!isGlobal);
    final value = expression.evaluate(context);
    if (value == null) {
      context.state = .error;
      return null;
    }
    context.locals[index] = value;
    return null;
  }

  @override
  void mark(ScriptReachability context) {
    if (isGlobal) {
      if (context.forceGlobalWrites) {
        context.globals.add(index);
      }
      if (context.globals.contains(index)) {
        expression.mark(context);
      } else {
        context.pendingGlobalStatements
            .putIfAbsent(index, () => [])
            .add(expression);
      }
    } else {
      expression.mark(context);
    }
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (isGlobal && !builder.reachability.globals.contains(index)) {
      return;
    }

    expression.addInstructions(builder);
    if (isGlobal) {
      builder.addInstruction(StoreGlobalValueInstruction(index));
    } else {
      builder.addInstruction(
        StoreLocalValueInstruction(index, isInitialization),
      );
    }
  }
}

class StoreIndexedGlobalValueAstNode({
  required final int globalValueIndex,
  required final AstNode indexExpression,
  required final AstNode expression,
}) extends AstNode with IndexedValueMixin {
  this {
    globalIndexOffset = IndexedValueMixin.calculateIndexOffset(
      indexExpression,
      globalValueIndex,
    );
  }

  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  void mark(ScriptReachability context) {
    if (context.forceGlobalWrites) {
      context.globals.add(globalValueIndex);
    }
    if (context.globals.contains(globalValueIndex)) {
      indexExpression.mark(context);
      expression.mark(context);
    } else {
      // Storing does not mark the value as used.
      // Capture the expressions as pending evaluation.
      context.pendingGlobalStatements.putIfAbsent(globalValueIndex, () => [])
        ..add(indexExpression)
        ..add(expression);
    }
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (builder.reachability.globals.contains(globalValueIndex)) {
      if (indexExpression.isConstant()) {
        expression.addInstructions(builder);
        builder.addInstruction(
          StoreGlobalValueInstruction(
            globalValueIndex + indexExpression.constantValue(),
          ),
        );
      } else {
        indexExpression.addInstructions(builder);
        expression.addInstructions(builder);
        builder.addInstruction(
          StoreIndexedGlobalValueInstruction(
            globalValueIndex + globalIndexOffset,
          ),
        );
      }
    }
  }

  int globalIndexOffset = 0;
}

class StoreIndexedLocalValueAstNode({
  required final int localValueIndex,
  required final AstNode indexExpression,
  required final AstNode expression,
}) extends AstNode with IndexedValueMixin {
  this {
    localIndexOffset = IndexedValueMixin.calculateIndexOffset(
      indexExpression,
      localValueIndex,
    );
  }

  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => indexExpression.isPure() && expression.isPure();

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    final index = indexExpression.evaluate(context);
    if (index == null || !index.isInt()) {
      context.state = .error;
      return null;
    }
    final value = expression.evaluate(context);
    if (value == null) {
      context.state = .error;
      return null;
    }
    context.locals[localValueIndex + index.intValue] = value;
    return null;
  }

  @override
  void mark(ScriptReachability context) {
    indexExpression.mark(context);
    expression.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    if (indexExpression.isConstant()) {
      expression.addInstructions(builder);
      builder.addInstruction(
        StoreLocalValueInstruction(
          localValueIndex + indexExpression.constantValue(),
          false,
        ),
      );
    } else {
      indexExpression.addInstructions(builder);
      expression.addInstructions(builder);
      builder.addInstruction(
        StoreIndexedLocalValueInstruction(localValueIndex + localIndexOffset),
      );
    }
  }

  int localIndexOffset = 0;
}

class ReturnAstNode(final AstNode? expression) extends AstNode {
  @override
  bool isReturn() => true;

  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => expression?.isPure() ?? true;

  @override
  ExecutionValue? evaluate(ExecutionContext context) {
    final expression = this.expression;
    if (expression == null) {
      context.state = .finished;
      return null;
    }

    final value = expression.evaluate(context);
    if (value == null) {
      context.state = .error;
      return null;
    }
    context.returnValue = value;
    context.state = .finished;
    return null;
  }

  @override
  void mark(ScriptReachability context) {
    expression?.mark(context);
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    expression?.addInstructions(builder);
    builder.addInstruction(ReturnInstruction());
  }
}

class CallValueAstNode({
  required final AstNode value,
  required final List<AstNode> parameters,
}) extends AstNode {
  @override
  bool isReturn() => false;

  @override
  bool isConstant() => false;

  @override
  int constantValue() => throw UnsupportedError('Should not be invoked');

  @override
  bool isPure() => false;

  @override
  void mark(ScriptReachability context) {
    value.mark(context);
    for (final parameter in parameters) {
      parameter.mark(context);
    }
  }

  @override
  void addInstructions(ScriptByteCodeBuilder builder) {
    for (final parameter in parameters) {
      parameter.addInstructions(builder);
    }
    value.addInstructions(builder);
    builder.addInstruction(CallValueInstruction());
  }
}
