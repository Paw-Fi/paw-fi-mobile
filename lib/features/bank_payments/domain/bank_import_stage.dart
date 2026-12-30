/// How far the payments of a bank are that was just connected.
enum BankImportStage {
  /// They are on their way.
  running,

  /// They are still on their way: this bank takes longer than most.
  delayed,

  /// The latest are here, the older ones follow.
  history,
  done,

  /// The bank wants the user to sign in again first.
  needsReconnect,

  /// Somebody removed the connection meanwhile.
  gone;

  bool get isWaiting => this == running || this == delayed;
  bool get isFinal => this == done || needsAttention;
  bool get needsAttention => this == needsReconnect || this == gone;
}
