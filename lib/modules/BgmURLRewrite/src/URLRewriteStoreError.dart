// BgmURLRewrite
// Localized errors for URL rewrite validation and persistence.

/// Errors raised when validating, mutating, or persisting URL rewrite rules.
sealed class URLRewriteStoreError implements Exception {
  const URLRewriteStoreError();

  const factory URLRewriteStoreError.emptyName() = EmptyRuleNameError;
  const factory URLRewriteStoreError.duplicateName(String name) =
      DuplicateRuleNameError;
  const factory URLRewriteStoreError.emptyPattern() = EmptyRulePatternError;
  const factory URLRewriteStoreError.invalidPattern(String detail) =
      InvalidRulePatternError;
  const factory URLRewriteStoreError.invalidVersion() = InvalidRuleVersionError;
  const factory URLRewriteStoreError.builtInRuleNotDeletable() =
      BuiltInRuleNotDeletableError;
  const factory URLRewriteStoreError.builtInRuleFieldLocked() =
      BuiltInRuleFieldLockedError;
  const factory URLRewriteStoreError.ruleNotFound() = RuleNotFoundError;
  const factory URLRewriteStoreError.persistenceFailed(String detail) =
      RulePersistenceFailedError;

  /// Localized Chinese error description suitable for display.
  String get message;

  @override
  String toString() => message;
}

final class EmptyRuleNameError extends URLRewriteStoreError {
  const EmptyRuleNameError();

  @override
  String get message => '名称不能为空';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is EmptyRuleNameError;

  @override
  int get hashCode => (EmptyRuleNameError).hashCode;
}

final class DuplicateRuleNameError extends URLRewriteStoreError {
  final String name;

  const DuplicateRuleNameError(this.name);

  @override
  String get message => '已存在名为“$name”的规则';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DuplicateRuleNameError && other.name == name;

  @override
  int get hashCode => Object.hash(DuplicateRuleNameError, name);
}

final class EmptyRulePatternError extends URLRewriteStoreError {
  const EmptyRulePatternError();

  @override
  String get message => '原始 URL 不能为空';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is EmptyRulePatternError;

  @override
  int get hashCode => (EmptyRulePatternError).hashCode;
}

final class InvalidRulePatternError extends URLRewriteStoreError {
  final String detail;

  const InvalidRulePatternError(this.detail);

  @override
  String get message => '原始 URL 不是有效的正则表达式：$detail';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InvalidRulePatternError && other.detail == detail;

  @override
  int get hashCode => Object.hash(InvalidRulePatternError, detail);
}

final class InvalidRuleVersionError extends URLRewriteStoreError {
  const InvalidRuleVersionError();

  @override
  String get message => '版本必须为纯数字';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is InvalidRuleVersionError;

  @override
  int get hashCode => (InvalidRuleVersionError).hashCode;
}

final class BuiltInRuleNotDeletableError extends URLRewriteStoreError {
  const BuiltInRuleNotDeletableError();

  @override
  String get message => '内置规则不能删除';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is BuiltInRuleNotDeletableError;

  @override
  int get hashCode => (BuiltInRuleNotDeletableError).hashCode;
}

final class BuiltInRuleFieldLockedError extends URLRewriteStoreError {
  const BuiltInRuleFieldLockedError();

  @override
  String get message => '内置规则只能修改替换 URL';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is BuiltInRuleFieldLockedError;

  @override
  int get hashCode => (BuiltInRuleFieldLockedError).hashCode;
}

final class RuleNotFoundError extends URLRewriteStoreError {
  const RuleNotFoundError();

  @override
  String get message => '规则不存在';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is RuleNotFoundError;

  @override
  int get hashCode => (RuleNotFoundError).hashCode;
}

final class RulePersistenceFailedError extends URLRewriteStoreError {
  final String detail;

  const RulePersistenceFailedError(this.detail);

  @override
  String get message => '保存规则失败：$detail';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RulePersistenceFailedError && other.detail == detail;

  @override
  int get hashCode => Object.hash(RulePersistenceFailedError, detail);
}
