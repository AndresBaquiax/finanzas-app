import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/account_model.dart';
import '../models/budget_limit_model.dart';
import '../models/category_model.dart';
import '../models/detected_payment_model.dart';
import '../models/loan_model.dart';
import '../models/recurring_payment_model.dart';
import '../models/transaction_model.dart';
import '../models/user_settings_model.dart';
import 'payment_parser.dart';

class FinanceStore extends ChangeNotifier {
  static const _kAccountsKey = 'finanzas_accounts_v2';
  static const _kCategoriesKey = 'finanzas_categories_v2';
  static const _kTransactionsKey = 'finanzas_transactions_v2';
  static const _kRecurringKey = 'finanzas_recurring_v2';
  static const _kBudgetsKey = 'finanzas_budgets_v2';
  static const _kSettingsKey = 'finanzas_settings_v2';
  static const _kDetectedKey = 'finanzas_detected_v1';
  static const _kLoansKey = 'finanzas_loans_v1';
  static const _kPeopleKey = 'finanzas_people_v1';
  static const MethodChannel _detectorChannel = MethodChannel(
    'com.personal.finanzas/payment_detector',
  );

  SharedPreferences? _prefs;
  bool _initialized = false;

  List<AccountModel> _accounts = [];
  Map<String, AccountModel> _accountById = {};

  List<CategoryModel> _categories = [];
  List<CategoryModel> _expenseCategories = [];
  List<CategoryModel> _incomeCategories = [];
  Map<String, CategoryModel> _categoryById = {};

  List<TransactionModel> _transactions = [];
  List<RecurringPaymentModel> _recurringPayments = [];
  List<BudgetLimitModel> _budgets = [];
  List<DetectedPaymentModel> _detectedPayments = [];
  List<LoanModel> _loans = [];
  List<String> _savedPeople = [];
  bool _hasNotificationListenerAccess = false;
  bool _hasSmsPermission = false;
  UserSettingsModel _settings = const UserSettingsModel(
    userName: 'Mi Cuenta',
    userEmail: '',
  );
  int _periodOffset = 0;

  bool get initialized => _initialized;
  List<AccountModel> get accounts => _accounts;
  List<CategoryModel> get categories => _categories;
  List<TransactionModel> get transactions => _transactions;
  List<RecurringPaymentModel> get recurringPayments => _recurringPayments;
  List<BudgetLimitModel> get budgets => _budgets;
  List<DetectedPaymentModel> get detectedPayments => _detectedPayments;
  List<LoanModel> get loans => _loans;
  List<String> get knownPeople {
    final set = <String>{..._savedPeople};
    for (final l in _loans) {
      if (l.personName.trim().isNotEmpty) {
        set.add(l.personName.trim());
      }
    }
    return set.toList(growable: false);
  }
  List<DetectedPaymentModel> get pendingDetectedPayments => _detectedPayments
      .where((d) => !d.isApplied)
      .toList(growable: false);
  bool get hasNotificationListenerAccess => _hasNotificationListenerAccess;
  bool get hasSmsPermission => _hasSmsPermission;
  UserSettingsModel get settings => _settings;
  int get periodOffset => _periodOffset;

  DateTimeRange get activeDateRange =>
      computePeriodRange(offset: _periodOffset);

  int _daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

  DateTime _addMonthsClamped(DateTime d, int monthsToAdd) {
    final totalMonths = d.year * 12 + (d.month - 1) + monthsToAdd;
    final targetYear = totalMonths ~/ 12;
    final targetMonth = (totalMonths % 12) + 1;
    final clampedDay = d.day.clamp(1, _daysInMonth(targetYear, targetMonth));
    return DateTime(
      targetYear,
      targetMonth,
      clampedDay,
      d.hour,
      d.minute,
      d.second,
      d.millisecond,
      d.microsecond,
    );
  }

  /// Returns the 1-based installment numbers of [tx] that fall within [range].
  /// For non-installment transactions, returns `[1]` if `tx.date` is in [range].
  List<int> installmentIndicesInRange(
    TransactionModel tx,
    DateTimeRange range,
  ) {
    if (!tx.isInstallment) {
      return isDateInRange(tx.date, range) ? const [1] : const [];
    }
    final indices = <int>[];
    for (var k = 0; k < tx.installmentsTotal; k++) {
      final instDate = _addMonthsClamped(tx.date, k);
      if (isDateInRange(instDate, range)) {
        indices.add(k + 1);
      }
    }
    return indices;
  }

  int _installmentCountInMonth(TransactionModel tx, DateTime month) {
    if (!tx.isInstallment) {
      return (tx.date.year == month.year && tx.date.month == month.month)
          ? 1
          : 0;
    }
    var count = 0;
    for (var k = 0; k < tx.installmentsTotal; k++) {
      final instDate = _addMonthsClamped(tx.date, k);
      if (instDate.year == month.year && instDate.month == month.month) {
        count++;
      }
    }
    return count;
  }

  /// Returns the portion of an expense transaction [tx] attributable to [range]
  /// or [month], splitting installment purchases across their monthly cuotas.
  double effectiveExpenseAmountInRange(
    TransactionModel tx, {
    DateTimeRange? range,
    DateTime? month,
  }) {
    if (tx.type != TransactionType.expense) return 0.0;
    if (range != null) {
      if (!tx.isInstallment) {
        return isDateInRange(tx.date, range) ? tx.amount : 0.0;
      }
      final count = installmentIndicesInRange(tx, range).length;
      if (count == 0) return 0.0;
      return (tx.amount / tx.installmentsTotal) * count;
    }
    if (month != null) {
      if (!tx.isInstallment) {
        return (tx.date.year == month.year && tx.date.month == month.month)
            ? tx.amount
            : 0.0;
      }
      final count = _installmentCountInMonth(tx, month);
      if (count == 0) return 0.0;
      return (tx.amount / tx.installmentsTotal) * count;
    }
    return tx.amount;
  }

  DateTimeRange computePeriodRange({int offset = 0, DateTime? reference}) {
    final now = reference ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    if (_settings.periodMode == 'custom_range' &&
        _settings.customPeriodStart != null &&
        _settings.customPeriodEnd != null) {
      final rawStart = _settings.customPeriodStart!;
      final rawEnd = _settings.customPeriodEnd!;
      var start = DateTime(rawStart.year, rawStart.month, rawStart.day);
      var end = DateTime(
        rawEnd.year,
        rawEnd.month,
        rawEnd.day,
        23,
        59,
        59,
        999,
      );
      if (end.isBefore(start)) {
        end = DateTime(start.year, start.month, start.day, 23, 59, 59, 999);
      }
      return DateTimeRange(start: start, end: end);
    }

    if (_settings.periodMode == 'cutoff_cycle') {
      return computeCutoffCycleRange(
        _settings.financialCutoffDay,
        offset: offset,
        reference: today,
      );
    }

    return computeCalendarMonthRange(offset: offset, reference: today);
  }

  DateTimeRange computeCutoffCycleRange(
    int cutoffDay, {
    int offset = 0,
    DateTime? reference,
  }) {
    final now = reference ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final cutoff = cutoffDay.clamp(1, 31);
    final clampedTodayCutoff = cutoff.clamp(
      1,
      _daysInMonth(today.year, today.month),
    );
    final baseMonthOffset = today.day >= clampedTodayCutoff ? 0 : -1;
    final totalMonthOffset = baseMonthOffset + offset;

    final startMonth = DateTime(
      today.year,
      today.month + totalMonthOffset,
      1,
    );
    final startDay = cutoff.clamp(
      1,
      _daysInMonth(startMonth.year, startMonth.month),
    );
    final start = DateTime(startMonth.year, startMonth.month, startDay);

    final nextMonth = DateTime(startMonth.year, startMonth.month + 1, 1);
    final nextDay = cutoff.clamp(
      1,
      _daysInMonth(nextMonth.year, nextMonth.month),
    );
    final nextCycleStart = DateTime(nextMonth.year, nextMonth.month, nextDay);
    final endDay = nextCycleStart.subtract(const Duration(days: 1));
    final end = DateTime(
      endDay.year,
      endDay.month,
      endDay.day,
      23,
      59,
      59,
      999,
    );
    return DateTimeRange(start: start, end: end);
  }

  DateTimeRange computeCalendarMonthRange({
    int offset = 0,
    DateTime? reference,
  }) {
    final now = reference ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final targetMonth = DateTime(today.year, today.month + offset, 1);
    final start = DateTime(targetMonth.year, targetMonth.month, 1);
    final lastDay = DateTime(targetMonth.year, targetMonth.month + 1, 0);
    final end = DateTime(
      lastDay.year,
      lastDay.month,
      lastDay.day,
      23,
      59,
      59,
      999,
    );
    return DateTimeRange(start: start, end: end);
  }

  bool isDateInRange(DateTime date, DateTimeRange range) {
    return !date.isBefore(range.start) && !date.isAfter(range.end);
  }

  DateTime? scheduledDateInRange(int dayOfMonth, DateTimeRange range) {
    final startDay = DateTime(
      range.start.year,
      range.start.month,
      range.start.day,
    );
    final endDay = DateTime(range.end.year, range.end.month, range.end.day);
    var m = DateTime(range.start.year, range.start.month, 1);
    final endMonth = DateTime(range.end.year, range.end.month, 1);

    while (!m.isAfter(endMonth)) {
      final d = dayOfMonth.clamp(1, _daysInMonth(m.year, m.month));
      final candidate = DateTime(m.year, m.month, d);
      if (!candidate.isBefore(startDay) && !candidate.isAfter(endDay)) {
        return candidate;
      }
      m = DateTime(m.year, m.month + 1, 1);
    }
    return null;
  }

  String periodKeyForDay(int dayOfMonth, DateTimeRange range) {
    final dt = scheduledDateInRange(dayOfMonth, range) ?? range.start;
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
  }

  bool isRecurringQuincenaDoneInRange(
    RecurringPaymentModel rec,
    DateTimeRange range,
  ) {
    return rec.lastQuincenaYearMonth ==
        periodKeyForDay(rec.quincenaDay, range);
  }

  bool isRecurringDebitedInRange(
    RecurringPaymentModel rec,
    DateTimeRange range,
  ) {
    return rec.lastDebitedYearMonth == periodKeyForDay(rec.billingDay, range);
  }

  bool isRecurringFullyDoneInRange(
    RecurringPaymentModel rec,
    DateTimeRange range,
  ) {
    if (rec.isBiweeklySalary) {
      return isRecurringQuincenaDoneInRange(rec, range) &&
          isRecurringDebitedInRange(rec, range);
    }
    return isRecurringDebitedInRange(rec, range);
  }

  void shiftPeriod(int delta) {
    _periodOffset += delta;
    notifyListeners();
  }

  void resetPeriodOffset() {
    if (_periodOffset == 0) return;
    _periodOffset = 0;
    notifyListeners();
  }

  Future<void> updatePeriodConfig({
    required String mode,
    int? financialCutoffDay,
    DateTime? customStart,
    DateTime? customEnd,
  }) async {
    _settings = _settings.copyWith(
      periodMode: mode,
      financialCutoffDay: financialCutoffDay ?? _settings.financialCutoffDay,
      customPeriodStart: customStart,
      customPeriodEnd: customEnd,
      clearCustomPeriod: mode != 'custom_range',
    );
    _periodOffset = 0;
    _processDueRecurringPayments();
    notifyListeners();
    await _persistSettings();
  }

  List<CategoryModel> get expenseCategories => _expenseCategories;
  List<CategoryModel> get incomeCategories => _incomeCategories;

  AccountModel? get defaultAccount {
    if (_accounts.isEmpty) return null;
    for (final a in _accounts) {
      if (a.isDefault) return a;
    }
    return _accounts.first;
  }

  AccountModel? getAccountById(String? id) {
    if (id == null) return null;
    return _accountById[id];
  }

  CategoryModel? getCategoryById(String? id) {
    if (id == null) return null;
    return _categoryById[id];
  }

  void _rebuildAccountIndex() {
    _accountById = {for (final a in _accounts) a.id: a};
  }

  void _rebuildCategoryIndex() {
    _categoryById = {for (final c in _categories) c.id: c};
    _expenseCategories = _categories
        .where((c) => c.kind == CategoryKind.expense)
        .toList(growable: false);
    _incomeCategories = _categories
        .where((c) => c.kind == CategoryKind.income)
        .toList(growable: false);
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    await _removeLegacyV1Keys();
    _loadFromPrefs();
    _processDueRecurringPayments();
    _setupNativePaymentDetector();
    _initialized = true;
    notifyListeners();
  }

  Future<void> _removeLegacyV1Keys() async {
    final prefs = _prefs;
    if (prefs == null) return;
    if (prefs.containsKey('finanzas_accounts_v1')) {
      await prefs.remove('finanzas_accounts_v1');
      await prefs.remove('finanzas_transactions_v1');
      await prefs.remove('finanzas_recurring_v1');
      await prefs.remove('finanzas_budgets_v1');
    }
  }

  void _loadFromPrefs() {
    final prefs = _prefs;
    if (prefs == null) return;

    final settingsRaw = prefs.getString(_kSettingsKey);
    if (settingsRaw != null) {
      try {
        _settings = UserSettingsModel.fromJson(
          jsonDecode(settingsRaw) as Map<String, dynamic>,
        );
      } catch (_) {
        _settings = const UserSettingsModel(
          userName: 'Mi Cuenta',
          userEmail: '',
        );
      }
    }

    final categoriesRaw = prefs.getString(_kCategoriesKey);
    if (categoriesRaw != null) {
      try {
        final list = jsonDecode(categoriesRaw) as List<dynamic>;
        _categories = list
            .map((e) => CategoryModel.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {
        _categories = CategoryModel.defaultCategories();
      }
    } else {
      _categories = CategoryModel.defaultCategories();
      _persistCategories();
    }
    _rebuildCategoryIndex();

    final accountsRaw = prefs.getString(_kAccountsKey);
    if (accountsRaw != null) {
      try {
        final list = jsonDecode(accountsRaw) as List<dynamic>;
        _accounts = list
            .map((e) => AccountModel.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {
        _accounts = [];
      }
    } else {
      _accounts = [];
    }
    _rebuildAccountIndex();

    final txRaw = prefs.getString(_kTransactionsKey);
    if (txRaw != null) {
      try {
        final list = jsonDecode(txRaw) as List<dynamic>;
        _transactions = list
            .map((e) => TransactionModel.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {
        _transactions = [];
      }
    } else {
      _transactions = [];
    }

    final recRaw = prefs.getString(_kRecurringKey);
    if (recRaw != null) {
      try {
        final list = jsonDecode(recRaw) as List<dynamic>;
        _recurringPayments = list
            .map(
              (e) => RecurringPaymentModel.fromJson(e as Map<String, dynamic>),
            )
            .toList();
      } catch (_) {
        _recurringPayments = [];
      }
    } else {
      _recurringPayments = [];
    }

    final budgetsRaw = prefs.getString(_kBudgetsKey);
    if (budgetsRaw != null) {
      try {
        final list = jsonDecode(budgetsRaw) as List<dynamic>;
        _budgets = list
            .map((e) => BudgetLimitModel.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {
        _budgets = [];
      }
    } else {
      _budgets = [];
    }

    final detectedRaw = prefs.getString(_kDetectedKey);
    if (detectedRaw != null) {
      try {
        final list = jsonDecode(detectedRaw) as List<dynamic>;
        _detectedPayments = list
            .map(
              (e) => DetectedPaymentModel.fromJson(e as Map<String, dynamic>),
            )
            .toList();
      } catch (_) {
        _detectedPayments = [];
      }
    } else {
      _detectedPayments = [];
    }

    final loansRaw = prefs.getString(_kLoansKey);
    if (loansRaw != null) {
      try {
        final list = jsonDecode(loansRaw) as List<dynamic>;
        _loans = list
            .map((e) => LoanModel.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {
        _loans = [];
      }
    } else {
      _loans = [];
    }

    final peopleRaw = prefs.getString(_kPeopleKey);
    if (peopleRaw != null) {
      try {
        final list = jsonDecode(peopleRaw) as List<dynamic>;
        _savedPeople = list.map((e) => e.toString()).toList();
      } catch (_) {
        _savedPeople = [];
      }
    } else {
      _savedPeople = [];
    }

    _transactions.sort((a, b) => b.date.compareTo(a.date));
    _migrateLegacyDualCurrencyBalances();
  }

  void _migrateLegacyDualCurrencyBalances({bool persist = true}) {
    final rate = _settings.usdToGtqRate;
    bool changed = false;

    for (var i = 0; i < _accounts.length; i++) {
      final acc = _accounts[i];
      if (acc.type != AccountType.credit ||
          !acc.isDualCurrency ||
          acc.dualBalancesMigrated) {
        continue;
      }

      if (acc.currentBalanceUsd > 0 || acc.currentBalance <= 0.01) {
        _accounts[i] = acc.copyWith(dualBalancesMigrated: true);
        changed = true;
        continue;
      }

      // If there were already explicit USD card payments recorded, consider migrated
      final hasUsdPayments = _transactions.any(
        (tx) =>
            tx.targetAccountId == acc.id &&
            tx.categoryId == 'transfer_card_payment' &&
            tx.originalCurrency == 'USD',
      );
      if (hasUsdPayments) {
        _accounts[i] = acc.copyWith(dualBalancesMigrated: true);
        changed = true;
        continue;
      }

      // Walk unpaid expenses newest-to-oldest up to currentBalance to split out USD debt
      double runningGtq = 0.0;
      double migratedUsd = 0.0;
      double migratedUsdGtq = 0.0;
      final targetBal = acc.currentBalance;

      for (final tx in _transactions) {
        if (tx.accountId != acc.id || tx.type != TransactionType.expense) {
          continue;
        }
        if (runningGtq >= targetBal - 0.01) break;

        final txBalContribution = tx.cashbackDeductedFromBalance
            ? tx.netAmountAfterCashback
            : tx.amount;

        if (runningGtq + txBalContribution <= targetBal + 0.01) {
          runningGtq += txBalContribution;
          if (tx.originalCurrency == 'USD') {
            migratedUsd += tx.originalAmount;
            migratedUsdGtq += txBalContribution;
          }
        } else {
          final remaining = (targetBal - runningGtq).clamp(0.0, txBalContribution);
          runningGtq += remaining;
          if (tx.originalCurrency == 'USD' && txBalContribution > 0) {
            final ratio = remaining / txBalContribution;
            migratedUsd += tx.originalAmount * ratio;
            migratedUsdGtq += remaining;
          }
          break;
        }
      }

      final nextGtq = (targetBal - migratedUsdGtq).clamp(0.0, double.infinity);
      final nextTotal = (nextGtq + migratedUsd * rate).clamp(
        0.0,
        double.infinity,
      );

      _accounts[i] = acc.copyWith(
        currentBalance: nextTotal,
        currentBalanceGtq: nextGtq,
        currentBalanceUsd: migratedUsd,
        dualBalancesMigrated: true,
      );
      changed = true;
    }

    if (changed) {
      _rebuildAccountIndex();
      if (persist) {
        _persistAccounts();
      }
    }
  }

  Future<void> _persistSettings() async {
    await _prefs?.setString(_kSettingsKey, jsonEncode(_settings.toJson()));
  }

  Future<void> _persistCategories() async {
    await _prefs?.setString(
      _kCategoriesKey,
      jsonEncode(_categories.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _persistAccounts() async {
    await _prefs?.setString(
      _kAccountsKey,
      jsonEncode(_accounts.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _persistTransactions() async {
    await _prefs?.setString(
      _kTransactionsKey,
      jsonEncode(_transactions.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _persistRecurring() async {
    await _prefs?.setString(
      _kRecurringKey,
      jsonEncode(_recurringPayments.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _persistBudgets() async {
    await _prefs?.setString(
      _kBudgetsKey,
      jsonEncode(_budgets.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _persistDetected() async {
    await _prefs?.setString(
      _kDetectedKey,
      jsonEncode(_detectedPayments.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _persistLoans() async {
    await _prefs?.setString(
      _kLoansKey,
      jsonEncode(_loans.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _persistPeople() async {
    await _prefs?.setString(_kPeopleKey, jsonEncode(_savedPeople));
  }

  Future<void> _persistAll() async {
    await Future.wait([
      _persistSettings(),
      _persistCategories(),
      _persistAccounts(),
      _persistTransactions(),
      _persistRecurring(),
      _persistBudgets(),
      _persistDetected(),
      _persistLoans(),
      _persistPeople(),
    ]);
  }

  int _idSeq = 0;
  String _genId(String prefix) =>
      '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${++_idSeq}';

  void _processDueRecurringPayments() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final range = computePeriodRange(offset: 0, reference: now);
    bool changed = false;

    for (var i = 0; i < _recurringPayments.length; i++) {
      final rec = _recurringPayments[i];
      if (!rec.isActive || !rec.autoDebit) continue;
      final account = getAccountById(rec.accountId);
      if (account == null) continue;

      if (rec.isBiweeklySalary) {
        // 1. Check Quincena (1st half)
        final qDate = scheduledDateInRange(rec.quincenaDay, range);
        final qKey = periodKeyForDay(rec.quincenaDay, range);
        if (qDate != null &&
            !today.isBefore(qDate) &&
            rec.lastQuincenaYearMonth != qKey) {
          _executeRecurringQuincenaInternal(_recurringPayments[i], now, qKey);
          changed = true;
        }
        // 2. Check End of Month (2nd half + Bono - ISR)
        final currentRec = _recurringPayments[i];
        final bDate = scheduledDateInRange(currentRec.billingDay, range);
        final bKey = periodKeyForDay(currentRec.billingDay, range);
        if (bDate != null &&
            !today.isBefore(bDate) &&
            currentRec.lastDebitedYearMonth != bKey) {
          _executeRecurringDebitInternal(currentRec, now, bKey);
          changed = true;
        }
      } else {
        if (rec.payFrequency == 'pago_unico' &&
            rec.lastDebitedYearMonth != null) {
          continue;
        }
        final bDate = scheduledDateInRange(rec.billingDay, range);
        final bKey = periodKeyForDay(rec.billingDay, range);
        if (bDate == null || rec.lastDebitedYearMonth == bKey) continue;
        if (!today.isBefore(bDate)) {
          _executeRecurringDebitInternal(rec, now, bKey);
          changed = true;
        }
      }
    }

    if (changed) {
      _transactions.sort((a, b) => b.date.compareTo(a.date));
      _persistAccounts();
      _persistTransactions();
      _persistRecurring();
    }
  }

  void _executeRecurringQuincenaInternal(
    RecurringPaymentModel rec,
    DateTime date,
    String yearMonth, {
    double? overrideAmount,
    String? overrideAccountId,
  }) {
    final targetAccountId = overrideAccountId ?? rec.accountId;
    final rate = rec.currency == 'USD' ? _settings.usdToGtqRate : 1.0;
    final recommended = rec.quincenaNetAmount;
    final quincenaAmount = overrideAmount ?? recommended;
    final convertedAmount = rec.currency == 'USD'
        ? quincenaAmount * rate
        : quincenaAmount;

    String note =
        'Quincena (50% Salario): ${rec.name} (${quincenaAmount.toStringAsFixed(2)})';
    if (overrideAmount != null && (overrideAmount - recommended).abs() > 0.01) {
      final diff = overrideAmount - recommended;
      final sign = diff >= 0 ? '+' : '-';
      note =
          'Quincena: ${rec.name} (Rec. ${recommended.toStringAsFixed(2)} $sign${diff.abs().toStringAsFixed(2)})';
    }

    final tx = TransactionModel(
      id: _genId('tx_rec_q1'),
      accountId: targetAccountId,
      type: TransactionType.income,
      amount: convertedAmount,
      originalAmount: quincenaAmount,
      originalCurrency: rec.currency,
      exchangeRateUsed: rate,
      categoryId: rec.categoryId,
      categoryName: rec.categoryName,
      subcategory: rec.subcategory,
      note: note,
      date: date,
      isRecurringGenerated: true,
    );

    _transactions.insert(0, tx);
    _applyAccountDelta(
      targetAccountId,
      TransactionType.income,
      convertedAmount,
      currency: rec.currency,
      originalAmount: quincenaAmount,
    );

    final idx = _recurringPayments.indexWhere((r) => r.id == rec.id);
    if (idx != -1) {
      _recurringPayments[idx] = _recurringPayments[idx].copyWith(
        lastQuincenaYearMonth: yearMonth,
      );
    }
  }

  void _executeRecurringDebitInternal(
    RecurringPaymentModel rec,
    DateTime date,
    String yearMonth, {
    double? overrideAmount,
    String? overrideAccountId,
  }) {
    final targetAccountId = overrideAccountId ?? rec.accountId;
    final rate = rec.currency == 'USD' ? _settings.usdToGtqRate : 1.0;

    if (rec.isIncome) {
      final recommended = rec.isBiweeklySalary
          ? rec.endOfMonthNetAmount
          : rec.netEffectiveAmount;
      final netAmount = overrideAmount ?? recommended;
      final convertedAmount = rec.currency == 'USD'
          ? netAmount * rate
          : netAmount;

      final details = <String>[];
      if (rec.isBiweeklySalary) {
        details.add('50% Base ${(rec.amount / 2.0).toStringAsFixed(2)}');
      } else if (rec.hasBonoDeLey || rec.calculateIsr || rec.deductIgss) {
        details.add('Base ${rec.amount.toStringAsFixed(2)}');
      }
      if (rec.hasBonoDeLey && rec.effectiveBonoDeLey > 0) {
        details.add('+ Bono ${rec.effectiveBonoDeLey.toStringAsFixed(2)}');
      }
      if (rec.calculateIsr && rec.isrDeduction > 0) {
        details.add('- ISR ${rec.isrDeduction.toStringAsFixed(2)}');
      }
      if (rec.deductIgss && rec.igssDeduction > 0) {
        details.add('- IGSS ${rec.igssDeduction.toStringAsFixed(2)}');
      }
      if (overrideAmount != null &&
          (overrideAmount - recommended).abs() > 0.01) {
        final diff = overrideAmount - recommended;
        final sign = diff >= 0 ? '+' : '-';
        details.add('Ajuste $sign${diff.abs().toStringAsFixed(2)}');
      }
      final noteSuffix = details.isNotEmpty ? ' (${details.join(' ')})' : '';
      final prefixTitle = rec.isBiweeklySalary
          ? 'Fin de Mes: ${rec.name}'
          : 'Ingreso (${rec.incomeRegimeLabel}): ${rec.name}';

      final tx = TransactionModel(
        id: _genId('tx_rec_inc'),
        accountId: targetAccountId,
        type: TransactionType.income,
        amount: convertedAmount,
        originalAmount: netAmount,
        originalCurrency: rec.currency,
        exchangeRateUsed: rate,
        categoryId: rec.categoryId,
        categoryName: rec.categoryName,
        subcategory: rec.subcategory,
        note: '$prefixTitle$noteSuffix',
        date: date,
        isRecurringGenerated: true,
      );

      _transactions.insert(0, tx);
      _applyAccountDelta(
        targetAccountId,
        TransactionType.income,
        convertedAmount,
        currency: rec.currency,
        originalAmount: netAmount,
      );
    } else if (rec.isTransfer && rec.targetAccountId != null) {
      final convertedAmount = rec.currency == 'USD'
          ? rec.amount * rate
          : rec.amount;

      final sourceAcc = getAccountById(rec.accountId);
      final targetAcc = getAccountById(rec.targetAccountId);
      if (sourceAcc != null && targetAcc != null) {
        final tx = TransactionModel(
          id: _genId('tx_rec_trf'),
          accountId: rec.accountId,
          targetAccountId: rec.targetAccountId,
          type: TransactionType.transfer,
          amount: convertedAmount,
          originalAmount: rec.amount,
          originalCurrency: rec.currency,
          exchangeRateUsed: rate,
          categoryId: 'cat_transfer',
          categoryName: 'Transferencia Automática',
          subcategory: '${sourceAcc.name} → ${targetAcc.name}',
          note: 'Transferencia recurrente: ${rec.name}',
          date: date,
          isRecurringGenerated: true,
        );

        _transactions.insert(0, tx);
        _applyAccountDelta(
          rec.accountId,
          TransactionType.expense,
          convertedAmount,
          currency: rec.currency,
          originalAmount: rec.amount,
        );
        _applyAccountDelta(
          rec.targetAccountId!,
          TransactionType.income,
          convertedAmount,
          currency: rec.currency,
          originalAmount: rec.amount,
        );
      }
    } else {
      final convertedAmount = rec.currency == 'USD'
          ? rec.amount * rate
          : rec.amount;

      final account = getAccountById(rec.accountId);
      final cashbackPercent = account != null
          ? account.resolveCashbackPercent(
              categoryId: rec.categoryId,
              subcategory: rec.subcategory,
            )
          : 0.0;
      final cashbackEarned = cashbackPercent > 0
          ? convertedAmount * (cashbackPercent / 100.0)
          : 0.0;

      final tx = TransactionModel(
        id: _genId('tx_rec'),
        accountId: rec.accountId,
        type: TransactionType.expense,
        amount: convertedAmount,
        originalAmount: rec.amount,
        originalCurrency: rec.currency,
        exchangeRateUsed: rate,
        categoryId: rec.categoryId,
        categoryName: rec.categoryName,
        subcategory: rec.subcategory,
        note: 'Pago recurrente: ${rec.name}',
        date: date,
        isRecurringGenerated: true,
        cashbackEarned: cashbackEarned,
        cashbackPercentUsed: cashbackPercent,
        cashbackDeductedFromBalance: false,
      );

      final cashbackEarnedOriginal = (account != null && rec.currency == 'USD')
          ? (cashbackPercent > 0 ? rec.amount * (cashbackPercent / 100.0) : 0.0)
          : cashbackEarned;
      final isDualUsd =
          (account?.isDualCurrency ?? false) && rec.currency == 'USD';

      _transactions.insert(0, tx);
      _applyAccountDelta(
        rec.accountId,
        TransactionType.expense,
        convertedAmount,
        cashbackDelta: isDualUsd ? cashbackEarnedOriginal : cashbackEarned,
        currency: rec.currency,
        originalAmount: rec.amount,
        cashbackCurrency: isDualUsd ? 'USD' : _settings.primaryCurrency,
      );
    }

    final idx = _recurringPayments.indexWhere((r) => r.id == rec.id);
    if (idx != -1) {
      _recurringPayments[idx] = _recurringPayments[idx].copyWith(
        lastDebitedYearMonth: yearMonth,
      );
    }
  }

  void _applyAccountDelta(
    String accountId,
    TransactionType type,
    double amountInPrimary, {
    double cashbackDelta = 0.0,
    String currency = 'GTQ',
    double? originalAmount,
    String? cashbackCurrency,
  }) {
    final idx = _accounts.indexWhere((a) => a.id == accountId);
    if (idx == -1) return;
    final acc = _accounts[idx];

    AccountModel updated;
    if (acc.type == AccountType.credit) {
      final rate = _settings.usdToGtqRate;
      final isUsdBucket =
          acc.isDualCurrency && currency.toUpperCase() == 'USD';
      final cbCurrency = (cashbackCurrency ?? currency).toUpperCase();
      final isUsdCashback = acc.isDualCurrency && cbCurrency == 'USD';

      var nextCbGtq = acc.cashbackGtq;
      var nextCbUsd = acc.accumulatedCashbackUsd;
      if (isUsdCashback) {
        nextCbUsd = (nextCbUsd + cashbackDelta).clamp(0.0, double.infinity);
      } else {
        nextCbGtq = (nextCbGtq + cashbackDelta).clamp(0.0, double.infinity);
      }
      final nextCashback =
          nextCbGtq + (acc.isDualCurrency ? nextCbUsd * rate : 0.0);

      if (type == TransactionType.expense || type == TransactionType.income) {
        final sign = type == TransactionType.expense ? 1.0 : -1.0;
        var nextGtq = acc.balanceGtq;
        var nextUsd = acc.currentBalanceUsd;

        if (isUsdBucket) {
          final usdDelta =
              originalAmount ?? (rate > 0 ? amountInPrimary / rate : amountInPrimary);
          nextUsd = (nextUsd + sign * usdDelta).clamp(0.0, double.infinity);
        } else {
          nextGtq = (nextGtq + sign * amountInPrimary).clamp(
            0.0,
            double.infinity,
          );
        }

        final nextTotal = (nextGtq + nextUsd * rate).clamp(0.0, double.infinity);
        updated = acc.copyWith(
          currentBalance: nextTotal,
          currentBalanceGtq: nextGtq,
          currentBalanceUsd: nextUsd,
          accumulatedCashback: nextCashback,
          accumulatedCashbackGtq: nextCbGtq,
          accumulatedCashbackUsd: nextCbUsd,
        );
      } else {
        updated = acc;
      }
    } else {
      if (type == TransactionType.expense) {
        updated = acc.copyWith(
          currentBalance: acc.currentBalance - amountInPrimary,
        );
      } else if (type == TransactionType.income) {
        updated = acc.copyWith(
          currentBalance: acc.currentBalance + amountInPrimary,
        );
      } else {
        updated = acc;
      }
    }

    _accounts[idx] = updated;
    _accountById[accountId] = updated;
  }

  Future<void> saveAccount({
    String? id,
    required String name,
    required String description,
    required AccountType type,
    required double initialBalance,
    double? explicitCurrentBalance,
    double? explicitCurrentBalanceUsd,
    required int colorValue,
    required String emoji,
    required bool isDefault,
    double annualInterestRate = 0.0,
    double creditLimit = 0.0,
    int cutoffDay = 15,
    int paymentDueDay = 5,
    bool isPaidThisCycle = false,
    bool isDualCurrency = false,
    bool hasCashback = false,
    double defaultCashbackPercent = 0.0,
    List<CashbackRule> cashbackRules = const [],
    String cardLast4Digits = '',
  }) async {
    if (isDefault) {
      _accounts = _accounts.map((a) => a.copyWith(isDefault: false)).toList();
    } else if (_accounts.isEmpty) {
      isDefault = true;
    }

    final rate = _settings.usdToGtqRate;

    if (id != null) {
      final idx = _accounts.indexWhere((a) => a.id == id);
      if (idx != -1) {
        final existing = _accounts[idx];
        final nextUsd = (type == AccountType.credit && isDualCurrency)
            ? (explicitCurrentBalanceUsd ?? existing.currentBalanceUsd)
            : 0.0;
        final nextGtq = explicitCurrentBalance ??
            (existing.balanceGtq + (initialBalance - existing.initialBalance));
        final updatedCurrentBalance = (type == AccountType.credit && isDualCurrency)
            ? (nextGtq + nextUsd * rate)
            : nextGtq;

        _accounts[idx] = existing.copyWith(
          name: name,
          description: description,
          type: type,
          initialBalance: initialBalance,
          currentBalance: updatedCurrentBalance,
          currentBalanceGtq: nextGtq,
          currentBalanceUsd: nextUsd,
          colorValue: colorValue,
          emoji: emoji,
          isDefault: isDefault,
          annualInterestRate: annualInterestRate,
          creditLimit: creditLimit,
          cutoffDay: cutoffDay,
          paymentDueDay: paymentDueDay,
          isPaidThisCycle: isPaidThisCycle,
          isDualCurrency: isDualCurrency,
          dualBalancesMigrated: true,
          hasCashback: hasCashback,
          defaultCashbackPercent: defaultCashbackPercent,
          cashbackRules: List<CashbackRule>.unmodifiable(cashbackRules),
          cardLast4Digits: cardLast4Digits,
        );
      }
    } else {
      final nextUsd = (type == AccountType.credit && isDualCurrency)
          ? (explicitCurrentBalanceUsd ?? 0.0)
          : 0.0;
      final nextGtq = explicitCurrentBalance ?? initialBalance;
      final totalBal = (type == AccountType.credit && isDualCurrency)
          ? (nextGtq + nextUsd * rate)
          : nextGtq;

      final newAcc = AccountModel(
        id: _genId('acc'),
        name: name,
        description: description,
        type: type,
        initialBalance: initialBalance,
        currentBalance: totalBal,
        currentBalanceGtq: nextGtq,
        currentBalanceUsd: nextUsd,
        colorValue: colorValue,
        emoji: emoji,
        isDefault: isDefault,
        annualInterestRate: annualInterestRate,
        creditLimit: creditLimit,
        cutoffDay: cutoffDay,
        paymentDueDay: paymentDueDay,
        isPaidThisCycle: isPaidThisCycle,
        isDualCurrency: isDualCurrency,
        dualBalancesMigrated: true,
        hasCashback: hasCashback,
        defaultCashbackPercent: defaultCashbackPercent,
        cashbackRules: List<CashbackRule>.unmodifiable(cashbackRules),
        cardLast4Digits: cardLast4Digits,
      );
      _accounts.add(newAcc);
    }

    if (!_accounts.any((a) => a.isDefault) && _accounts.isNotEmpty) {
      _accounts[0] = _accounts[0].copyWith(isDefault: true);
    }

    _rebuildAccountIndex();
    notifyListeners();
    await _persistAccounts();
  }

  Future<void> setDefaultAccount(String accountId) async {
    _accounts = _accounts
        .map((a) => a.copyWith(isDefault: a.id == accountId))
        .toList();
    _rebuildAccountIndex();
    notifyListeners();
    await _persistAccounts();
  }

  Future<void> toggleCreditCardPaidStatus(String accountId, bool isPaid) async {
    final idx = _accounts.indexWhere((a) => a.id == accountId);
    if (idx == -1) return;
    final updated = _accounts[idx].copyWith(isPaidThisCycle: isPaid);
    _accounts[idx] = updated;
    _accountById[accountId] = updated;
    notifyListeners();
    await _persistAccounts();
  }

  DateTime getLastCutoffDate(AccountModel card, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final cutoff = card.cutoffDay.clamp(1, 31);
    final thisMonthDay = cutoff.clamp(1, _daysInMonth(ref.year, ref.month));
    if (ref.day >= thisMonthDay) {
      return DateTime(ref.year, ref.month, thisMonthDay, 23, 59, 59, 999);
    }
    final prevMonth = DateTime(ref.year, ref.month - 1, 1);
    final prevDay = cutoff.clamp(
      1,
      _daysInMonth(prevMonth.year, prevMonth.month),
    );
    return DateTime(
      prevMonth.year,
      prevMonth.month,
      prevDay,
      23,
      59,
      59,
      999,
    );
  }

  int _countInstallmentsBilledByCutoff(
    DateTime txDate,
    int cutoffDay,
    int installmentsTotal,
    DateTime lastCutoff,
  ) {
    if (txDate.isAfter(lastCutoff)) return 0;
    final clampedDay = cutoffDay.clamp(
      1,
      _daysInMonth(txDate.year, txDate.month),
    );
    final sameMonthCutoff = DateTime(
      txDate.year,
      txDate.month,
      clampedDay,
      23,
      59,
      59,
      999,
    );
    final DateTime firstCutoff;
    if (txDate.isAfter(sameMonthCutoff)) {
      final nextMonth = DateTime(txDate.year, txDate.month + 1, 1);
      final nextDay = cutoffDay.clamp(
        1,
        _daysInMonth(nextMonth.year, nextMonth.month),
      );
      firstCutoff = DateTime(
        nextMonth.year,
        nextMonth.month,
        nextDay,
        23,
        59,
        59,
        999,
      );
    } else {
      firstCutoff = sameMonthCutoff;
    }
    final monthsElapsed =
        (lastCutoff.year - firstCutoff.year) * 12 +
        (lastCutoff.month - firstCutoff.month);
    return (monthsElapsed + 1).clamp(1, installmentsTotal);
  }

  ({double cutoff, double today}) _computeCardBucketBalances({
    required AccountModel card,
    required DateTime lastCutoff,
    required double currentBucketBalance,
    required bool isUsdBucket,
  }) {
    if (currentBucketBalance <= 0.005) return (cutoff: 0.0, today: 0.0);

    final events =
        <({TransactionModel tx, int index, double delta, bool isExpense})>[];

    // Walk newest-first list in reverse so ties keep oldest-inserted first.
    for (var i = _transactions.length - 1; i >= 0; i--) {
      final tx = _transactions[i];
      if (tx.accountId != card.id && tx.targetAccountId != card.id) {
        continue;
      }

      if (tx.type == TransactionType.expense && tx.accountId == card.id) {
        final txIsUsd = card.isDualCurrency && tx.originalCurrency == 'USD';
        if (txIsUsd != isUsdBucket) continue;
        final double delta;
        if (isUsdBucket) {
          delta = (tx.cashbackDeductedFromBalance && tx.amount > 0)
              ? tx.originalAmount * (tx.netAmountAfterCashback / tx.amount)
              : tx.originalAmount;
        } else {
          delta = tx.cashbackDeductedFromBalance
              ? tx.netAmountAfterCashback
              : tx.amount;
        }
        events.add((tx: tx, index: i, delta: delta, isExpense: true));
      } else if (tx.type == TransactionType.income && tx.accountId == card.id) {
        final txIsUsd = card.isDualCurrency && tx.originalCurrency == 'USD';
        if (txIsUsd != isUsdBucket) continue;
        final delta = -(isUsdBucket ? tx.originalAmount : tx.amount);
        events.add((tx: tx, index: i, delta: delta, isExpense: false));
      } else if (tx.type == TransactionType.transfer) {
        if (tx.categoryId == 'cashback_settlement' &&
            tx.accountId == card.id) {
          if (isUsdBucket) continue;
          events.add((tx: tx, index: i, delta: -tx.amount, isExpense: false));
        } else if (tx.targetAccountId == card.id && tx.accountId != card.id) {
          final txIsUsd = card.isDualCurrency && tx.originalCurrency == 'USD';
          if (txIsUsd != isUsdBucket) continue;
          final delta = -(isUsdBucket ? tx.originalAmount : tx.amount);
          events.add((tx: tx, index: i, delta: delta, isExpense: false));
        } else if (tx.accountId == card.id && tx.targetAccountId != card.id) {
          final txIsUsd = card.isDualCurrency && tx.originalCurrency == 'USD';
          if (txIsUsd != isUsdBucket) continue;
          final delta = isUsdBucket ? tx.originalAmount : tx.amount;
          events.add((tx: tx, index: i, delta: delta, isExpense: false));
        }
      }
    }

    events.sort((a, b) {
      final cmp = a.tx.date.compareTo(b.tx.date);
      if (cmp != 0) return cmp;
      return b.index.compareTo(a.index);
    });

    var txNet = 0.0;
    var postCutoff = 0.0;
    for (final e in events) {
      txNet += e.delta;
      if (e.isExpense && e.tx.date.isAfter(lastCutoff)) {
        postCutoff += e.delta;
      }
    }

    var running = currentBucketBalance - txNet;
    var accumulatedUnbilledPreCutoff = 0.0;
    var accumulatedUnbilledAll = 0.0;

    for (final e in events) {
      running += e.delta;
      if (e.isExpense && e.tx.isInstallment) {
        if (e.tx.date.isAfter(lastCutoff)) {
          accumulatedUnbilledAll += e.delta;
        } else {
          final billed = _countInstallmentsBilledByCutoff(
            e.tx.date,
            card.cutoffDay,
            e.tx.installmentsTotal,
            lastCutoff,
          );
          final unbilledCount = e.tx.installmentsTotal - billed;
          if (unbilledCount > 0) {
            final unbilled =
                e.delta * (unbilledCount / e.tx.installmentsTotal);
            accumulatedUnbilledPreCutoff += unbilled;
            accumulatedUnbilledAll += unbilled;
          }
        }
      }
      if (e.delta < 0) {
        final nonNegativeRunning = running < 0.0 ? 0.0 : running;
        if (accumulatedUnbilledPreCutoff > nonNegativeRunning) {
          accumulatedUnbilledPreCutoff = nonNegativeRunning;
        }
        if (accumulatedUnbilledAll > nonNegativeRunning) {
          accumulatedUnbilledAll = nonNegativeRunning;
        }
      }
    }

    if (accumulatedUnbilledPreCutoff > currentBucketBalance) {
      accumulatedUnbilledPreCutoff = currentBucketBalance;
    }
    if (accumulatedUnbilledAll > currentBucketBalance) {
      accumulatedUnbilledAll = currentBucketBalance;
    }

    final cutoffBalance =
        (currentBucketBalance - postCutoff - accumulatedUnbilledPreCutoff)
            .clamp(0.0, currentBucketBalance);
    final todayBalance = (currentBucketBalance - accumulatedUnbilledAll).clamp(
      0.0,
      currentBucketBalance,
    );
    return (
      cutoff: cutoffBalance <= 0.005 ? 0.0 : cutoffBalance,
      today: todayBalance <= 0.005 ? 0.0 : todayBalance,
    );
  }

  ({double gtq, double usd}) getCardCutoffBalances(
    AccountModel card, {
    DateTime? now,
  }) {
    if (card.type != AccountType.credit) {
      return (gtq: 0.0, usd: 0.0);
    }
    final lastCutoff = getLastCutoffDate(card, now: now);
    final gtq = _computeCardBucketBalances(
      card: card,
      lastCutoff: lastCutoff,
      currentBucketBalance: card.balanceGtq,
      isUsdBucket: false,
    );
    final usd = card.isDualCurrency
        ? _computeCardBucketBalances(
            card: card,
            lastCutoff: lastCutoff,
            currentBucketBalance: card.currentBalanceUsd,
            isUsdBucket: true,
          )
        : (cutoff: 0.0, today: 0.0);
    return (gtq: gtq.cutoff, usd: usd.cutoff);
  }

  /// Returns the net payable balances at cutoff and today after excluding
  /// unbilled future installments and automatically subtracting each
  /// currency's accumulated cashback (GTQ and USD separately).
  ({
    double cutoffGtq,
    double cutoffUsd,
    double todayGtq,
    double todayUsd,
    double rawCutoffGtq,
    double rawCutoffUsd,
  }) getCardPayableBalances(AccountModel card, {DateTime? now}) {
    if (card.type != AccountType.credit) {
      return (
        cutoffGtq: 0.0,
        cutoffUsd: 0.0,
        todayGtq: 0.0,
        todayUsd: 0.0,
        rawCutoffGtq: 0.0,
        rawCutoffUsd: 0.0,
      );
    }
    final lastCutoff = getLastCutoffDate(card, now: now);
    final gtq = _computeCardBucketBalances(
      card: card,
      lastCutoff: lastCutoff,
      currentBucketBalance: card.balanceGtq,
      isUsdBucket: false,
    );
    final usd = card.isDualCurrency
        ? _computeCardBucketBalances(
            card: card,
            lastCutoff: lastCutoff,
            currentBucketBalance: card.currentBalanceUsd,
            isUsdBucket: true,
          )
        : (cutoff: 0.0, today: 0.0);

    final cbGtq = card.cashbackGtq;
    final cbUsd = card.isDualCurrency ? card.accumulatedCashbackUsd : 0.0;

    final netCutoffGtq = (gtq.cutoff - cbGtq).clamp(0.0, gtq.cutoff);
    final netTodayGtq = (gtq.today - cbGtq).clamp(0.0, gtq.today);
    final netCutoffUsd = card.isDualCurrency
        ? (usd.cutoff - cbUsd).clamp(0.0, usd.cutoff)
        : 0.0;
    final netTodayUsd = card.isDualCurrency
        ? (usd.today - cbUsd).clamp(0.0, usd.today)
        : 0.0;

    return (
      cutoffGtq: netCutoffGtq <= 0.005 ? 0.0 : netCutoffGtq,
      cutoffUsd: netCutoffUsd <= 0.005 ? 0.0 : netCutoffUsd,
      todayGtq: netTodayGtq <= 0.005 ? 0.0 : netTodayGtq,
      todayUsd: netTodayUsd <= 0.005 ? 0.0 : netTodayUsd,
      rawCutoffGtq: gtq.cutoff,
      rawCutoffUsd: usd.cutoff,
    );
  }

  Future<void> liquidateCardCashback(String creditAccountId) async {
    final idx = _accounts.indexWhere((a) => a.id == creditAccountId);
    if (idx == -1) return;
    final acc = _accounts[idx];
    if (acc.type != AccountType.credit) return;

    final rate = _settings.usdToGtqRate;
    var gtqBal = acc.balanceGtq;
    var usdBal = acc.currentBalanceUsd;
    var cbGtq = acc.cashbackGtq;
    var cbUsd = acc.isDualCurrency ? acc.accumulatedCashbackUsd : 0.0;

    if (cbGtq <= 0.005 && cbUsd <= 0.005) return;

    final usedGtq = cbGtq.clamp(0.0, gtqBal);
    gtqBal -= usedGtq;
    cbGtq -= usedGtq;

    var usedUsd = 0.0;
    if (acc.isDualCurrency && cbUsd > 0.005 && usdBal > 0.005) {
      usedUsd = cbUsd.clamp(0.0, usdBal);
      usdBal -= usedUsd;
      cbUsd -= usedUsd;
    }

    if (usedGtq <= 0.005 && usedUsd <= 0.005) return;

    final nextCashbackTotal =
        cbGtq + (acc.isDualCurrency ? cbUsd * rate : 0.0);
    final newTotal = (gtqBal + usdBal * rate).clamp(0.0, double.infinity);
    final updated = acc.copyWith(
      currentBalance: newTotal <= 0.01 ? 0.0 : newTotal,
      currentBalanceGtq: gtqBal <= 0.01 ? 0.0 : gtqBal,
      currentBalanceUsd: usdBal <= 0.01 ? 0.0 : usdBal,
      accumulatedCashback: nextCashbackTotal <= 0.005 ? 0.0 : nextCashbackTotal,
      accumulatedCashbackGtq: cbGtq <= 0.005 ? 0.0 : cbGtq,
      accumulatedCashbackUsd: cbUsd <= 0.005 ? 0.0 : cbUsd,
    );

    _accounts[idx] = updated;
    _accountById[creditAccountId] = updated;

    final now = DateTime.now();
    if (usedGtq > 0.005) {
      _transactions.insert(
        0,
        TransactionModel(
          id: _genId('tx_cb'),
          accountId: creditAccountId,
          targetAccountId: creditAccountId,
          type: TransactionType.transfer,
          amount: usedGtq,
          originalAmount: usedGtq,
          originalCurrency: _settings.primaryCurrency,
          exchangeRateUsed: 1.0,
          categoryId: 'cashback_settlement',
          categoryName: 'Liquidación de Cashback',
          subcategory: acc.name,
          note: 'Cashback liquidado al corte (${acc.name})',
          date: now,
        ),
      );
    }
    if (usedUsd > 0.005) {
      _transactions.insert(
        0,
        TransactionModel(
          id: _genId('tx_cb_usd'),
          accountId: creditAccountId,
          targetAccountId: creditAccountId,
          type: TransactionType.transfer,
          amount: usedUsd * rate,
          originalAmount: usedUsd,
          originalCurrency: 'USD',
          exchangeRateUsed: rate,
          categoryId: 'cashback_settlement',
          categoryName: 'Liquidación de Cashback',
          subcategory: acc.name,
          note: 'Cashback USD liquidado al corte (${acc.name})',
          date: now,
        ),
      );
    }

    notifyListeners();
    await Future.wait([_persistAccounts(), _persistTransactions()]);
  }

  Future<bool> payCreditCardFromAccount({
    required String creditAccountId,
    required String sourceAccountId,
    double? amountInPrimary,
    double? amountInPayCurrency,
    String payCurrency = 'GTQ',
    bool markCutoffPaid = false,
    bool autoApplyCashback = true,
  }) async {
    final creditAcc = getAccountById(creditAccountId);
    final sourceAcc = getAccountById(sourceAccountId);
    if (creditAcc == null || sourceAcc == null) return false;
    if (sourceAcc.type == AccountType.credit) return false;

    final effectiveCurrency =
        (creditAcc.isDualCurrency && payCurrency.toUpperCase() == 'USD')
        ? 'USD'
        : _settings.primaryCurrency;
    final isUsdPay = effectiveCurrency == 'USD';
    final rate = isUsdPay ? _settings.usdToGtqRate : 1.0;

    final payAmount = amountInPayCurrency ?? amountInPrimary ?? 0.0;
    final availableCbBefore = isUsdPay
        ? creditAcc.accumulatedCashbackUsd
        : creditAcc.cashbackGtq;
    final debtBefore = isUsdPay
        ? creditAcc.currentBalanceUsd
        : creditAcc.balanceGtq;
    final canCoverWithCashbackOnly =
        autoApplyCashback && availableCbBefore > 0.005 && debtBefore > 0.005;

    if (payAmount <= 0 && !canCoverWithCashbackOnly) return false;

    final now = DateTime.now();

    if (payAmount > 0) {
      final primaryAmount = isUsdPay ? payAmount * rate : payAmount;

      _applyAccountDelta(
        sourceAccountId,
        TransactionType.expense,
        primaryAmount,
      );
      _applyAccountDelta(
        creditAccountId,
        TransactionType.income,
        primaryAmount,
        currency: effectiveCurrency,
        originalAmount: payAmount,
      );

      final tx = TransactionModel(
        id: _genId('tx_pay'),
        accountId: sourceAccountId,
        targetAccountId: creditAccountId,
        type: TransactionType.transfer,
        amount: primaryAmount,
        originalAmount: payAmount,
        originalCurrency: effectiveCurrency,
        exchangeRateUsed: rate,
        categoryId: 'transfer_card_payment',
        categoryName: 'Pago de Tarjeta',
        subcategory: creditAcc.name,
        note: isUsdPay
            ? 'Pago USD a ${creditAcc.name} desde ${sourceAcc.name}'
            : 'Pago a ${creditAcc.name} desde ${sourceAcc.name}',
        date: now,
      );
      _transactions.insert(0, tx);
    }

    if (autoApplyCashback) {
      final afterPayCredit = getAccountById(creditAccountId);
      if (afterPayCredit != null) {
        final remainingDebt = isUsdPay
            ? afterPayCredit.currentBalanceUsd
            : afterPayCredit.balanceGtq;
        final availableCb = isUsdPay
            ? afterPayCredit.accumulatedCashbackUsd
            : afterPayCredit.cashbackGtq;
        final cbToApply = availableCb.clamp(0.0, remainingDebt);

        if (cbToApply > 0.005) {
          final cbPrimary = isUsdPay ? cbToApply * rate : cbToApply;
          _applyAccountDelta(
            creditAccountId,
            TransactionType.income,
            cbPrimary,
            cashbackDelta: -cbToApply,
            currency: effectiveCurrency,
            originalAmount: cbToApply,
            cashbackCurrency: effectiveCurrency,
          );
          _transactions.insert(
            0,
            TransactionModel(
              id: _genId(isUsdPay ? 'tx_cb_usd' : 'tx_cb'),
              accountId: creditAccountId,
              targetAccountId: creditAccountId,
              type: TransactionType.transfer,
              amount: cbPrimary,
              originalAmount: cbToApply,
              originalCurrency: effectiveCurrency,
              exchangeRateUsed: rate,
              categoryId: 'cashback_settlement',
              categoryName: 'Cashback Aplicado',
              subcategory: creditAcc.name,
              note: isUsdPay
                  ? 'Cashback USD descontado al pagar (${creditAcc.name})'
                  : 'Cashback descontado al pagar (${creditAcc.name})',
              date: now,
            ),
          );
        }
      }
    }

    final updatedCredit = getAccountById(creditAccountId);
    if (updatedCredit != null) {
      final cutoffRemaining = getCardCutoffBalances(updatedCredit);
      final cutoffSettled =
          cutoffRemaining.gtq <= 0.01 && cutoffRemaining.usd <= 0.01;
      final fullSettled = updatedCredit.currentBalance <= 0.01;
      final gtqSettled = updatedCredit.balanceGtq <= 0.01;
      final usdSettled = updatedCredit.currentBalanceUsd <= 0.01;

      if (fullSettled ||
          gtqSettled ||
          usdSettled ||
          markCutoffPaid ||
          cutoffSettled) {
        final idx = _accounts.indexWhere((a) => a.id == creditAccountId);
        if (idx != -1) {
          final nextGtq = (fullSettled || gtqSettled)
              ? 0.0
              : updatedCredit.balanceGtq;
          final nextUsd = (fullSettled || usdSettled)
              ? 0.0
              : updatedCredit.currentBalanceUsd;
          final nextAcc = _accounts[idx].copyWith(
            currentBalance: fullSettled ? 0.0 : (nextGtq + nextUsd * rate),
            currentBalanceGtq: nextGtq,
            currentBalanceUsd: nextUsd,
            isPaidThisCycle:
                (fullSettled || markCutoffPaid || cutoffSettled)
                ? true
                : updatedCredit.isPaidThisCycle,
          );
          _accounts[idx] = nextAcc;
          _accountById[creditAccountId] = nextAcc;
        }
      }
    }

    notifyListeners();
    await Future.wait([_persistAccounts(), _persistTransactions()]);
    return true;
  }

  Future<void> deleteAccount(String accountId) async {
    _accounts.removeWhere((a) => a.id == accountId);
    _transactions.removeWhere(
      (t) => t.accountId == accountId || t.targetAccountId == accountId,
    );
    _recurringPayments.removeWhere(
      (r) => r.accountId == accountId || r.targetAccountId == accountId,
    );
    _budgets.removeWhere((b) => b.accountId == accountId);
    if (!_accounts.any((a) => a.isDefault) && _accounts.isNotEmpty) {
      _accounts[0] = _accounts[0].copyWith(isDefault: true);
    }
    _rebuildAccountIndex();
    notifyListeners();
    await Future.wait([
      _persistAccounts(),
      _persistTransactions(),
      _persistRecurring(),
      _persistBudgets(),
    ]);
  }

  Future<void> addTransaction({
    required String accountId,
    String? targetAccountId,
    required TransactionType type,
    required double originalAmount,
    required String originalCurrency,
    required String categoryId,
    required String categoryName,
    required String subcategory,
    required String note,
    required DateTime date,
    int installmentsTotal = 1,
  }) async {
    final rate = originalCurrency == 'USD' ? _settings.usdToGtqRate : 1.0;
    final convertedTotal = originalCurrency == 'USD'
        ? originalAmount * rate
        : originalAmount;

    if (type == TransactionType.transfer && targetAccountId != null) {
      final sourceAcc = getAccountById(accountId);
      final targetAcc = getAccountById(targetAccountId);
      if (sourceAcc == null || targetAcc == null) return;

      _applyAccountDelta(
        accountId,
        TransactionType.expense,
        convertedTotal,
        currency: originalCurrency,
        originalAmount: originalAmount,
      );
      _applyAccountDelta(
        targetAccountId,
        TransactionType.income,
        convertedTotal,
        currency: originalCurrency,
        originalAmount: originalAmount,
      );

      final tx = TransactionModel(
        id: _genId('tx_trf'),
        accountId: accountId,
        targetAccountId: targetAccountId,
        type: TransactionType.transfer,
        amount: convertedTotal,
        originalAmount: originalAmount,
        originalCurrency: originalCurrency,
        exchangeRateUsed: rate,
        categoryId: 'cat_transfer',
        categoryName: 'Transferencia',
        subcategory: '${sourceAcc.name} → ${targetAcc.name}',
        note: note,
        date: date,
      );
      _transactions.insert(0, tx);
    } else {
      final account = getAccountById(accountId);
      final isCreditInstallment =
          account?.type == AccountType.credit &&
          type == TransactionType.expense &&
          installmentsTotal > 1;

      final cashbackPercent =
          (account != null && type == TransactionType.expense)
          ? account.resolveCashbackPercent(
              categoryId: categoryId,
              subcategory: subcategory,
            )
          : 0.0;
      final cashbackEarned = cashbackPercent > 0
          ? convertedTotal * (cashbackPercent / 100.0)
          : 0.0;

      final tx = TransactionModel(
        id: _genId(isCreditInstallment ? 'tx_inst' : 'tx'),
        accountId: accountId,
        type: type,
        amount: convertedTotal,
        originalAmount: originalAmount,
        originalCurrency: originalCurrency,
        exchangeRateUsed: rate,
        categoryId: categoryId,
        categoryName: categoryName,
        subcategory: subcategory,
        note: note,
        date: date,
        installmentsTotal: isCreditInstallment ? installmentsTotal : 1,
        installmentCurrent: 1,
        cashbackEarned: cashbackEarned,
        cashbackPercentUsed: cashbackPercent,
        cashbackDeductedFromBalance: false,
      );
      final isDualUsd =
          (account?.isDualCurrency ?? false) && originalCurrency == 'USD';
      final cashbackDeltaForAccount = isDualUsd
          ? (cashbackPercent > 0
                ? originalAmount * (cashbackPercent / 100.0)
                : 0.0)
          : cashbackEarned;

      _transactions.insert(0, tx);
      _applyAccountDelta(
        accountId,
        type,
        convertedTotal,
        cashbackDelta: cashbackDeltaForAccount,
        currency: originalCurrency,
        originalAmount: originalAmount,
        cashbackCurrency: isDualUsd ? 'USD' : _settings.primaryCurrency,
      );
    }

    if (_transactions.length > 1 &&
        _transactions[0].date.isBefore(_transactions[1].date)) {
      _transactions.sort((a, b) => b.date.compareTo(a.date));
    }
    notifyListeners();
    await Future.wait([_persistAccounts(), _persistTransactions()]);
  }

  Future<void> updateTransaction({
    required String transactionId,
    required String accountId,
    required double originalAmount,
    required String originalCurrency,
    required String categoryId,
    required String categoryName,
    required String subcategory,
    required String note,
    required DateTime date,
    int? installmentsTotal,
  }) async {
    final idx = _transactions.indexWhere((t) => t.id == transactionId);
    if (idx == -1) return;
    final oldTx = _transactions[idx];

    if (oldTx.type == TransactionType.income) {
      _applyAccountDelta(
        oldTx.accountId,
        TransactionType.expense,
        oldTx.amount,
        currency: oldTx.originalCurrency,
        originalAmount: oldTx.originalAmount,
      );
    } else if (oldTx.type == TransactionType.expense) {
      final oldAcc = getAccountById(oldTx.accountId);
      final oldIsDualUsd =
          (oldAcc?.isDualCurrency ?? false) &&
          oldTx.originalCurrency == 'USD';
      final revertAmount = oldTx.cashbackDeductedFromBalance
          ? oldTx.netAmountAfterCashback
          : oldTx.amount;
      final revertOriginalAmount =
          (oldTx.cashbackDeductedFromBalance && oldTx.amount > 0)
          ? oldTx.originalAmount * (oldTx.netAmountAfterCashback / oldTx.amount)
          : oldTx.originalAmount;
      _applyAccountDelta(
        oldTx.accountId,
        TransactionType.income,
        revertAmount,
        cashbackDelta: -(oldIsDualUsd
            ? oldTx.cashbackEarnedOriginal
            : oldTx.cashbackEarned),
        currency: oldTx.originalCurrency,
        originalAmount: revertOriginalAmount,
        cashbackCurrency: oldIsDualUsd ? 'USD' : _settings.primaryCurrency,
      );
    }

    final rate = originalCurrency == 'USD' ? _settings.usdToGtqRate : 1.0;
    final convertedTotal = originalCurrency == 'USD'
        ? originalAmount * rate
        : originalAmount;
    final account = getAccountById(accountId);

    final isExpense = oldTx.type == TransactionType.expense;
    final nextInstallments =
        (isExpense &&
            account?.type == AccountType.credit &&
            (installmentsTotal ?? oldTx.installmentsTotal) > 1)
        ? (installmentsTotal ?? oldTx.installmentsTotal)
        : 1;

    final cashbackPercent = (account != null && isExpense)
        ? account.resolveCashbackPercent(
            categoryId: categoryId,
            subcategory: subcategory,
          )
        : 0.0;
    final cashbackEarned = cashbackPercent > 0
        ? convertedTotal * (cashbackPercent / 100.0)
        : 0.0;

    final updatedTx = oldTx.copyWith(
      accountId: accountId,
      amount: convertedTotal,
      originalAmount: originalAmount,
      originalCurrency: originalCurrency,
      exchangeRateUsed: rate,
      categoryId: categoryId,
      categoryName: categoryName,
      subcategory: subcategory,
      note: note,
      date: date,
      installmentsTotal: nextInstallments,
      cashbackEarned: cashbackEarned,
      cashbackPercentUsed: cashbackPercent,
      cashbackDeductedFromBalance: false,
    );

    final updatedIsDualUsd =
        (account?.isDualCurrency ?? false) && originalCurrency == 'USD';
    final updatedCashbackDelta = updatedIsDualUsd
        ? (cashbackPercent > 0
              ? originalAmount * (cashbackPercent / 100.0)
              : 0.0)
        : cashbackEarned;

    _transactions[idx] = updatedTx;
    _applyAccountDelta(
      accountId,
      updatedTx.type,
      convertedTotal,
      cashbackDelta: updatedCashbackDelta,
      currency: originalCurrency,
      originalAmount: originalAmount,
      cashbackCurrency: updatedIsDualUsd ? 'USD' : _settings.primaryCurrency,
    );

    _transactions.sort((a, b) => b.date.compareTo(a.date));
    notifyListeners();
    await Future.wait([_persistAccounts(), _persistTransactions()]);
  }

  Future<void> deleteTransaction(String transactionId) async {
    final idx = _transactions.indexWhere((t) => t.id == transactionId);
    if (idx == -1) return;
    final tx = _transactions[idx];

    if (tx.categoryId == 'cashback_settlement') {
      final cbAcc = getAccountById(tx.accountId);
      final isDualUsdCb =
          (cbAcc?.isDualCurrency ?? false) && tx.originalCurrency == 'USD';
      _applyAccountDelta(
        tx.accountId,
        TransactionType.expense,
        tx.amount,
        cashbackDelta: isDualUsdCb ? tx.originalAmount : tx.amount,
        currency: tx.originalCurrency,
        originalAmount: tx.originalAmount,
        cashbackCurrency: isDualUsdCb ? 'USD' : _settings.primaryCurrency,
      );
    } else if (tx.type == TransactionType.transfer &&
        tx.targetAccountId != null) {
      _applyAccountDelta(
        tx.accountId,
        TransactionType.income,
        tx.amount,
        currency: tx.originalCurrency,
        originalAmount: tx.originalAmount,
      );
      _applyAccountDelta(
        tx.targetAccountId!,
        TransactionType.expense,
        tx.amount,
        currency: tx.originalCurrency,
        originalAmount: tx.originalAmount,
      );
    } else if (tx.type == TransactionType.expense) {
      final expAcc = getAccountById(tx.accountId);
      final isDualUsdExp =
          (expAcc?.isDualCurrency ?? false) && tx.originalCurrency == 'USD';
      final revertAmount = tx.cashbackDeductedFromBalance
          ? tx.netAmountAfterCashback
          : tx.amount;
      final revertOriginalAmount =
          (tx.cashbackDeductedFromBalance && tx.amount > 0)
          ? tx.originalAmount * (tx.netAmountAfterCashback / tx.amount)
          : tx.originalAmount;
      _applyAccountDelta(
        tx.accountId,
        TransactionType.income,
        revertAmount,
        cashbackDelta: -(isDualUsdExp
            ? tx.cashbackEarnedOriginal
            : tx.cashbackEarned),
        currency: tx.originalCurrency,
        originalAmount: revertOriginalAmount,
        cashbackCurrency: isDualUsdExp ? 'USD' : _settings.primaryCurrency,
      );
    } else if (tx.type == TransactionType.income) {
      _applyAccountDelta(
        tx.accountId,
        TransactionType.expense,
        tx.amount,
        currency: tx.originalCurrency,
        originalAmount: tx.originalAmount,
      );
    }

    _transactions.removeAt(idx);

    if (tx.categoryId == 'transfer_card_payment' &&
        tx.targetAccountId != null) {
      final updatedCredit = getAccountById(tx.targetAccountId);
      if (updatedCredit != null &&
          updatedCredit.type == AccountType.credit &&
          updatedCredit.isPaidThisCycle) {
        final cutoffRemaining = getCardCutoffBalances(updatedCredit);
        if (cutoffRemaining.gtq > 0.01 || cutoffRemaining.usd > 0.01) {
          final accIdx = _accounts.indexWhere(
            (a) => a.id == tx.targetAccountId,
          );
          if (accIdx != -1) {
            final resetAcc = _accounts[accIdx].copyWith(isPaidThisCycle: false);
            _accounts[accIdx] = resetAcc;
            _accountById[tx.targetAccountId!] = resetAcc;
          }
        }
      }
    }
    notifyListeners();
    await Future.wait([_persistAccounts(), _persistTransactions()]);
  }

  Future<void> saveCategory({
    String? id,
    required String name,
    required String emoji,
    required CategoryKind kind,
    required List<String> subcategories,
    required int colorValue,
  }) async {
    if (id != null) {
      final idx = _categories.indexWhere((c) => c.id == id);
      if (idx != -1) {
        _categories[idx] = _categories[idx].copyWith(
          name: name,
          emoji: emoji,
          kind: kind,
          subcategories: subcategories,
          colorValue: colorValue,
        );
      }
    } else {
      _categories.add(
        CategoryModel(
          id: _genId('cat'),
          name: name,
          emoji: emoji,
          kind: kind,
          subcategories: subcategories,
          colorValue: colorValue,
          isCustom: true,
        ),
      );
    }
    _rebuildCategoryIndex();
    notifyListeners();
    await _persistCategories();
  }

  Future<void> addSubcategory(String categoryId, String newSubcategory) async {
    final idx = _categories.indexWhere((c) => c.id == categoryId);
    if (idx == -1) return;
    final current = List<String>.from(_categories[idx].subcategories);
    if (!current.contains(newSubcategory.trim())) {
      current.add(newSubcategory.trim());
      _categories[idx] = _categories[idx].copyWith(subcategories: current);
      _rebuildCategoryIndex();
      notifyListeners();
      await _persistCategories();
    }
  }

  Future<void> removeSubcategory(String categoryId, String subcategory) async {
    final idx = _categories.indexWhere((c) => c.id == categoryId);
    if (idx == -1) return;
    final current = List<String>.from(_categories[idx].subcategories)
      ..remove(subcategory);
    _categories[idx] = _categories[idx].copyWith(subcategories: current);
    _rebuildCategoryIndex();
    notifyListeners();
    await _persistCategories();
  }

  Future<void> deleteCategory(String categoryId) async {
    _categories.removeWhere((c) => c.id == categoryId);
    _rebuildCategoryIndex();
    notifyListeners();
    await _persistCategories();
  }

  Future<void> resetCategoriesToDefault() async {
    _categories = CategoryModel.defaultCategories();
    _rebuildCategoryIndex();
    notifyListeners();
    await _persistCategories();
  }

  Future<void> saveRecurringPayment({
    String? id,
    required String name,
    required double amount,
    required String currency,
    required String accountId,
    String? targetAccountId,
    required String categoryId,
    required String categoryName,
    required String subcategory,
    required int billingDay,
    required bool autoDebit,
    bool isIncome = false,
    bool isTransfer = false,
    String incomeRegime = 'planilla',
    String payFrequency = 'mensual',
    int quincenaDay = 15,
    bool deductionsAndBonoAtEndOfMonth = true,
    bool hasBonoDeLey = false,
    double bonoDeLeyAmount = 250.0,
    bool calculateIsr = false,
    String isrMode = 'sat_gt',
    double customIsrPercent = 5.0,
    bool deductIgss = false,
  }) async {
    if (id != null) {
      final idx = _recurringPayments.indexWhere((r) => r.id == id);
      if (idx != -1) {
        _recurringPayments[idx] = _recurringPayments[idx].copyWith(
          name: name,
          amount: amount,
          currency: currency,
          accountId: accountId,
          targetAccountId: isTransfer ? targetAccountId : null,
          categoryId: categoryId,
          categoryName: categoryName,
          subcategory: subcategory,
          billingDay: billingDay,
          autoDebit: autoDebit,
          isIncome: isIncome,
          isTransfer: isTransfer,
          incomeRegime: isIncome ? incomeRegime : 'planilla',
          payFrequency: isIncome ? payFrequency : 'mensual',
          quincenaDay: quincenaDay,
          deductionsAndBonoAtEndOfMonth: deductionsAndBonoAtEndOfMonth,
          hasBonoDeLey: isIncome ? hasBonoDeLey : false,
          bonoDeLeyAmount: isIncome ? bonoDeLeyAmount : 0.0,
          calculateIsr: isIncome ? calculateIsr : false,
          isrMode: isrMode,
          customIsrPercent: customIsrPercent,
          deductIgss: isIncome ? deductIgss : false,
        );
      }
    } else {
      final rec = RecurringPaymentModel(
        id: _genId('rec'),
        name: name,
        amount: amount,
        currency: currency,
        accountId: accountId,
        targetAccountId: isTransfer ? targetAccountId : null,
        categoryId: categoryId,
        categoryName: categoryName,
        subcategory: subcategory,
        billingDay: billingDay,
        autoDebit: autoDebit,
        isIncome: isIncome,
        isTransfer: isTransfer,
        incomeRegime: isIncome ? incomeRegime : 'planilla',
        payFrequency: isIncome ? payFrequency : 'mensual',
        quincenaDay: quincenaDay,
        deductionsAndBonoAtEndOfMonth: deductionsAndBonoAtEndOfMonth,
        hasBonoDeLey: isIncome ? hasBonoDeLey : false,
        bonoDeLeyAmount: isIncome ? bonoDeLeyAmount : 0.0,
        calculateIsr: isIncome ? calculateIsr : false,
        isrMode: isrMode,
        customIsrPercent: customIsrPercent,
        deductIgss: isIncome ? deductIgss : false,
      );
      _recurringPayments.add(rec);
    }
    _processDueRecurringPayments();
    notifyListeners();
    await _persistRecurring();
  }

  Future<void> creditRecurringIncome(
    String recurringId, {
    required bool isQuincena,
    required double customAmount,
    String? overrideAccountId,
    DateTime? date,
  }) async {
    final idx = _recurringPayments.indexWhere((r) => r.id == recurringId);
    if (idx == -1 || customAmount <= 0) return;
    final rec = _recurringPayments[idx];
    final range = activeDateRange;
    final now = date ?? DateTime.now();

    if (isQuincena) {
      final key = periodKeyForDay(rec.quincenaDay, range);
      _executeRecurringQuincenaInternal(
        rec,
        now,
        key,
        overrideAmount: customAmount,
        overrideAccountId: overrideAccountId,
      );
    } else {
      final key = periodKeyForDay(rec.billingDay, range);
      _executeRecurringDebitInternal(
        rec,
        now,
        key,
        overrideAmount: customAmount,
        overrideAccountId: overrideAccountId,
      );
    }

    _transactions.sort((a, b) => b.date.compareTo(a.date));
    notifyListeners();
    await Future.wait([
      _persistAccounts(),
      _persistTransactions(),
      _persistRecurring(),
    ]);
  }

  Future<void> toggleRecurringQuincenaThisMonth(String recurringId) async {
    final idx = _recurringPayments.indexWhere((r) => r.id == recurringId);
    if (idx == -1) return;
    final rec = _recurringPayments[idx];
    final range = activeDateRange;
    final key = periodKeyForDay(rec.quincenaDay, range);

    if (rec.lastQuincenaYearMonth == key) {
      _recurringPayments[idx] = rec.copyWith(clearLastQuincena: true);
    } else {
      _executeRecurringQuincenaInternal(rec, DateTime.now(), key);
    }
    notifyListeners();
    await Future.wait([
      _persistAccounts(),
      _persistTransactions(),
      _persistRecurring(),
    ]);
  }

  Future<void> toggleRecurringDebitedThisMonth(String recurringId) async {
    final idx = _recurringPayments.indexWhere((r) => r.id == recurringId);
    if (idx == -1) return;
    final rec = _recurringPayments[idx];
    final range = activeDateRange;
    final key = periodKeyForDay(rec.billingDay, range);

    if (rec.lastDebitedYearMonth == key) {
      _recurringPayments[idx] = rec.copyWith(clearLastDebited: true);
    } else {
      _executeRecurringDebitInternal(rec, DateTime.now(), key);
    }
    notifyListeners();
    await Future.wait([
      _persistAccounts(),
      _persistTransactions(),
      _persistRecurring(),
    ]);
  }

  Future<void> deleteRecurringPayment(String id) async {
    _recurringPayments.removeWhere((r) => r.id == id);
    notifyListeners();
    await _persistRecurring();
  }

  Future<void> saveBudgetLimit({
    String? id,
    required String name,
    required double monthlyLimit,
    String? accountId,
    String? categoryId,
    String? subcategory,
    required int colorValue,
    required String emoji,
  }) async {
    if (id != null) {
      final idx = _budgets.indexWhere((b) => b.id == id);
      if (idx != -1) {
        _budgets[idx] = _budgets[idx].copyWith(
          name: name,
          monthlyLimit: monthlyLimit,
          accountId: accountId,
          clearAccount: accountId == null,
          categoryId: categoryId,
          clearCategory: categoryId == null,
          subcategory: subcategory,
          clearSubcategory: subcategory == null,
          colorValue: colorValue,
          emoji: emoji,
        );
      }
    } else {
      _budgets.add(
        BudgetLimitModel(
          id: _genId('bud'),
          name: name,
          monthlyLimit: monthlyLimit,
          accountId: accountId,
          categoryId: categoryId,
          subcategory: subcategory,
          colorValue: colorValue,
          emoji: emoji,
        ),
      );
    }
    notifyListeners();
    await _persistBudgets();
  }

  Future<void> deleteBudgetLimit(String id) async {
    _budgets.removeWhere((b) => b.id == id);
    notifyListeners();
    await _persistBudgets();
  }

  // Loans & People management
  Future<void> addSavedPerson(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    if (!_savedPeople.any((p) => p.toLowerCase() == clean.toLowerCase())) {
      _savedPeople.add(clean);
      notifyListeners();
      await _persistPeople();
    }
  }

  Future<void> saveLoan({
    String? id,
    required LoanKind kind,
    required String personName,
    String personEmoji = '👤',
    String concept = '',
    required double principalAmount,
    double interestPercent = 0.0,
    required String currency,
    String? accountId,
    DateTime? dueDate,
    int installmentsCount = 1,
    bool affectAccountBalance = false,
  }) async {
    final cleanPerson = personName.trim();
    if (cleanPerson.isNotEmpty &&
        !_savedPeople.any(
          (p) => p.toLowerCase() == cleanPerson.toLowerCase(),
        )) {
      _savedPeople.add(cleanPerson);
    }

    if (id != null) {
      final idx = _loans.indexWhere((l) => l.id == id);
      if (idx != -1) {
        _loans[idx] = _loans[idx].copyWith(
          kind: kind,
          personName: cleanPerson,
          personEmoji: personEmoji,
          concept: concept.trim(),
          principalAmount: principalAmount,
          interestPercent: interestPercent,
          currency: currency,
          accountId: accountId,
          dueDate: dueDate,
          clearDueDate: dueDate == null,
          installmentsCount: installmentsCount,
        );
      }
    } else {
      final newLoan = LoanModel(
        id: _genId('loan'),
        kind: kind,
        personName: cleanPerson,
        personEmoji: personEmoji,
        concept: concept.trim(),
        principalAmount: principalAmount,
        interestPercent: interestPercent,
        currency: currency,
        accountId: accountId,
        createdAt: DateTime.now(),
        dueDate: dueDate,
        installmentsCount: installmentsCount,
      );
      _loans.insert(0, newLoan);

      if (affectAccountBalance &&
          accountId != null &&
          getAccountById(accountId) != null) {
        final rate = currency == 'USD' ? _settings.usdToGtqRate : 1.0;
        final converted = currency == 'USD'
            ? principalAmount * rate
            : principalAmount;
        final txType = kind == LoanKind.lent
            ? TransactionType.expense
            : TransactionType.income;

        final tx = TransactionModel(
          id: _genId('tx_loan'),
          accountId: accountId,
          type: txType,
          amount: converted,
          originalAmount: principalAmount,
          originalCurrency: currency,
          exchangeRateUsed: rate,
          categoryId: 'cat_loan',
          categoryName: kind == LoanKind.lent
              ? 'Préstamo otorgado'
              : 'Préstamo recibido',
          subcategory: cleanPerson,
          note: concept.trim().isNotEmpty
              ? '${kind == LoanKind.lent ? 'Presté a' : 'Me prestó'} $cleanPerson: ${concept.trim()}'
              : '${kind == LoanKind.lent ? 'Presté dinero a' : 'Me prestó dinero'} $cleanPerson',
          date: DateTime.now(),
        );
        _transactions.insert(0, tx);
        _applyAccountDelta(
          accountId,
          txType,
          converted,
          currency: currency,
          originalAmount: principalAmount,
        );
      }
    }

    notifyListeners();
    await Future.wait([
      _persistLoans(),
      _persistPeople(),
      _persistAccounts(),
      _persistTransactions(),
    ]);
  }

  Future<void> registerLoanPayment({
    required String loanId,
    required double amount,
    String? accountId,
    String note = '',
  }) async {
    final idx = _loans.indexWhere((l) => l.id == loanId);
    if (idx == -1 || amount <= 0) return;

    final loan = _loans[idx];
    final record = LoanPaymentRecord(
      id: _genId('lpay'),
      amount: amount,
      accountId: accountId,
      note: note.trim(),
      date: DateTime.now(),
    );

    final updatedPayments = [record, ...loan.payments];
    final newPaid = (loan.paidAmount + amount).clamp(0.0, loan.totalAmount);
    _loans[idx] = loan.copyWith(
      paidAmount: newPaid,
      payments: updatedPayments,
    );

    if (accountId != null && getAccountById(accountId) != null) {
      final rate = loan.currency == 'USD' ? _settings.usdToGtqRate : 1.0;
      final converted = loan.currency == 'USD' ? amount * rate : amount;
      // If we lent money, a payment is incoming money (income). If we borrowed, a payment is outgoing (expense).
      final txType = loan.kind == LoanKind.lent
          ? TransactionType.income
          : TransactionType.expense;

      final tx = TransactionModel(
        id: _genId('tx_lpay'),
        accountId: accountId,
        type: txType,
        amount: converted,
        originalAmount: amount,
        originalCurrency: loan.currency,
        exchangeRateUsed: rate,
        categoryId: 'cat_loan_payment',
        categoryName: loan.kind == LoanKind.lent
            ? 'Cobro de Préstamo'
            : 'Pago de Préstamo',
        subcategory: loan.personName,
        note: note.trim().isNotEmpty
            ? 'Abono (${loan.personName}): ${note.trim()}'
            : 'Abono de préstamo • ${loan.personName}',
        date: DateTime.now(),
      );
      _transactions.insert(0, tx);
      _applyAccountDelta(
        accountId,
        txType,
        converted,
        currency: loan.currency,
        originalAmount: amount,
      );
    }

    notifyListeners();
    await Future.wait([
      _persistLoans(),
      _persistAccounts(),
      _persistTransactions(),
    ]);
  }

  Future<void> deleteLoan(String loanId) async {
    _loans.removeWhere((l) => l.id == loanId);
    notifyListeners();
    await _persistLoans();
  }

  double calculateBudgetSpent(
    BudgetLimitModel budget, {
    DateTime? month,
    DateTimeRange? range,
  }) {
    final effectiveRange = range ?? (month == null ? activeDateRange : null);
    final filterAcc = budget.accountId != null && budget.accountId!.isNotEmpty
        ? budget.accountId
        : null;
    final filterCat = budget.categoryId != null && budget.categoryId!.isNotEmpty
        ? budget.categoryId
        : null;
    final filterSub =
        budget.subcategory != null && budget.subcategory!.isNotEmpty
        ? budget.subcategory!.toLowerCase()
        : null;

    var sum = 0.0;
    for (final tx in _transactions) {
      if (tx.type != TransactionType.expense) continue;
      if (tx.categoryId == 'cat_loan') continue;
      if (filterAcc != null && tx.accountId != filterAcc) continue;
      if (filterCat != null && tx.categoryId != filterCat) continue;
      if (filterSub != null && tx.subcategory.toLowerCase() != filterSub) {
        continue;
      }
      sum += effectiveExpenseAmountInRange(
        tx,
        range: effectiveRange,
        month: effectiveRange == null ? month : null,
      );
    }
    return sum;
  }

  double totalIncome({
    String? accountId,
    DateTime? month,
    DateTimeRange? range,
  }) {
    var sum = 0.0;
    for (final tx in _transactions) {
      if (tx.type != TransactionType.income) continue;
      if (accountId != null && tx.accountId != accountId) continue;
      if (range != null) {
        if (!isDateInRange(tx.date, range)) continue;
      } else if (month != null &&
          (tx.date.year != month.year || tx.date.month != month.month)) {
        continue;
      }
      sum += tx.amount;
    }
    return sum;
  }

  double totalExpenses({
    String? accountId,
    DateTime? month,
    DateTimeRange? range,
  }) {
    var sum = 0.0;
    for (final tx in _transactions) {
      if (tx.type != TransactionType.expense) continue;
      if (accountId != null && tx.accountId != accountId) continue;
      sum += effectiveExpenseAmountInRange(tx, range: range, month: month);
    }
    return sum;
  }

  Future<void> updateSettings(UserSettingsModel newSettings) async {
    final rateChanged = newSettings.usdToGtqRate != _settings.usdToGtqRate;
    _settings = newSettings;
    if (rateChanged) {
      final rate = _settings.usdToGtqRate;
      final cashbackDeltaByAccount = <String, double>{};
      final nonDualCreditDeltaByAccount = <String, double>{};

      for (var i = 0; i < _transactions.length; i++) {
        final tx = _transactions[i];
        if (tx.originalCurrency != 'USD' ||
            tx.type == TransactionType.transfer) {
          continue;
        }
        final newAmount = tx.originalAmount * rate;
        final newCashback =
            (tx.type == TransactionType.expense && tx.cashbackPercentUsed > 0)
            ? newAmount * (tx.cashbackPercentUsed / 100.0)
            : tx.cashbackEarned;

        final acc = getAccountById(tx.accountId);
        final cbDelta = newCashback - tx.cashbackEarned;
        if (cbDelta.abs() > 0.0001 &&
            !(acc != null && acc.type == AccountType.credit && acc.isDualCurrency)) {
          cashbackDeltaByAccount[tx.accountId] =
              (cashbackDeltaByAccount[tx.accountId] ?? 0.0) + cbDelta;
        }

        if (acc != null &&
            acc.type == AccountType.credit &&
            !acc.isDualCurrency) {
          final sign = tx.type == TransactionType.expense ? 1.0 : -1.0;
          nonDualCreditDeltaByAccount[tx.accountId] =
              (nonDualCreditDeltaByAccount[tx.accountId] ?? 0.0) +
              sign * (newAmount - tx.amount);
        }

        _transactions[i] = tx.copyWith(
          amount: newAmount,
          exchangeRateUsed: rate,
          cashbackEarned: newCashback,
        );
      }

      _accounts = _accounts.map((acc) {
        if (acc.type == AccountType.credit) {
          if (acc.isDualCurrency) {
            final total = (acc.balanceGtq + acc.currentBalanceUsd * rate).clamp(
              0.0,
              double.infinity,
            );
            final nextCbTotal =
                acc.cashbackGtq + acc.accumulatedCashbackUsd * rate;
            return acc.copyWith(
              currentBalance: total,
              accumulatedCashback: nextCbTotal,
            );
          } else {
            final cbDelta = cashbackDeltaByAccount[acc.id] ?? 0.0;
            final nextCb = (acc.cashbackGtq + cbDelta).clamp(
              0.0,
              double.infinity,
            );
            final gtqDelta = nonDualCreditDeltaByAccount[acc.id] ?? 0.0;
            final nextGtq = (acc.balanceGtq + gtqDelta).clamp(
              0.0,
              double.infinity,
            );
            return acc.copyWith(
              currentBalance: nextGtq,
              currentBalanceGtq: nextGtq,
              accumulatedCashback: nextCb,
              accumulatedCashbackGtq: nextCb,
            );
          }
        }
        return acc;
      }).toList();
      _rebuildAccountIndex();
      await Future.wait([_persistAccounts(), _persistTransactions()]);
    }
    notifyListeners();
    await _persistSettings();
  }

  Future<void> lockOrLogoutSession() async {
    _settings = _settings.copyWith(isSessionLocked: true);
    notifyListeners();
    await _persistSettings();
  }

  Future<bool> unlockSession({String? pinAttempt}) async {
    if (_settings.pinCode != null && _settings.pinCode!.isNotEmpty) {
      if (pinAttempt != _settings.pinCode) {
        return false;
      }
    }
    _settings = _settings.copyWith(isSessionLocked: false);
    notifyListeners();
    await _persistSettings();
    return true;
  }

  Future<void> clearAllUserData() async {
    _accounts = [];
    _transactions = [];
    _recurringPayments = [];
    _budgets = [];
    _detectedPayments = [];
    _loans = [];
    _savedPeople = [];
    _categories = CategoryModel.defaultCategories();
    _rebuildAccountIndex();
    _rebuildCategoryIndex();
    notifyListeners();
    await _persistAll();
  }

  void _setupNativePaymentDetector() {
    _detectorChannel.setMethodCallHandler((call) async {
      if (call.method == 'onPaymentDetected' && call.arguments is Map) {
        final raw = Map<String, dynamic>.from(call.arguments as Map);
        await _ingestRawNativeEvent(raw, isFromNativeListener: true);
      } else if (call.method == 'onPermissionsUpdated' &&
          call.arguments is Map) {
        final perms = Map<String, dynamic>.from(call.arguments as Map);
        _hasNotificationListenerAccess =
            (perms['notificationAccess'] as bool?) ?? false;
        _hasSmsPermission = (perms['smsPermission'] as bool?) ?? false;
        notifyListeners();
      }
    });
    refreshDetectorPermissionsAndQueue();
  }

  Future<void> refreshDetectorPermissionsAndQueue() async {
    try {
      final perms = await _detectorChannel.invokeMapMethod<String, dynamic>(
        'checkPermissions',
      );
      if (perms != null) {
        _hasNotificationListenerAccess =
            (perms['notificationAccess'] as bool?) ?? false;
        _hasSmsPermission = (perms['smsPermission'] as bool?) ?? false;
      }
      final queued = await _detectorChannel.invokeListMethod<dynamic>(
        'consumeQueuedPayments',
      );
      if (queued != null && queued.isNotEmpty) {
        for (final item in queued) {
          if (item is Map) {
            await _ingestRawNativeEvent(
              Map<String, dynamic>.from(item),
              isFromNativeListener: true,
            );
          }
        }
      }
      notifyListeners();
    } catch (_) {
      // Running in widget tests or non-Android host
    }
  }

  Future<bool> openNotificationListenerSettings() async {
    try {
      final opened = await _detectorChannel.invokeMethod<bool>(
        'openNotificationListenerSettings',
      );
      return opened ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openAppDetailsSettings() async {
    try {
      final opened = await _detectorChannel.invokeMethod<bool>(
        'openAppDetailsSettings',
      );
      return opened ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestSmsPermission() async {
    try {
      final granted = await _detectorChannel.invokeMethod<bool>(
        'requestSmsPermission',
      );
      _hasSmsPermission = granted ?? false;
      notifyListeners();
      return _hasSmsPermission;
    } catch (_) {
      return false;
    }
  }

  Future<DetectedPaymentModel?> processRawPaymentMessage({
    required String source,
    required String title,
    required String body,
    DateTime? timestamp,
  }) async {
    final map = <String, dynamic>{
      'id': _genId('det'),
      'source': source,
      'packageName': source,
      'title': title,
      'body': body,
      'timestamp': (timestamp ?? DateTime.now()).millisecondsSinceEpoch,
    };
    return _ingestRawNativeEvent(map, isFromNativeListener: false);
  }

  Future<DetectedPaymentModel?> _ingestRawNativeEvent(
    Map<String, dynamic> raw, {
    bool isFromNativeListener = false,
  }) async {
    final id = (raw['id'] as String?) ?? _genId('det');
    if (_detectedPayments.any((d) => d.id == id)) return null;

    final source = (raw['source'] as String?) ?? 'bank_notification';
    if (isFromNativeListener) {
      if (source == 'bank_sms' && !_settings.smsDetectorEnabled) {
        return null;
      }
      if ((source == 'google_wallet' || source == 'bank_notification') &&
          !_settings.walletDetectorEnabled) {
        return null;
      }
    }
    final pkg = (raw['packageName'] as String?) ?? '';
    final title = (raw['title'] as String?) ?? '';
    final body = (raw['body'] as String?) ?? '';
    final tsMs =
        (raw['timestamp'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch;
    final dt = DateTime.fromMillisecondsSinceEpoch(tsMs);

    final parsed = PaymentParser.parse(
      id: id,
      source: source,
      packageName: pkg,
      title: title,
      body: body,
      timestamp: dt,
      accounts: _accounts,
      expenseCategories: _expenseCategories,
      defaultCurrency: _settings.primaryCurrency,
    );

    if (parsed == null) return null;

    final canAutoApply =
        _settings.autoRegisterDetectedPayments &&
        parsed.matchedAccountId != null &&
        getAccountById(parsed.matchedAccountId) != null;

    if (canAutoApply) {
      final applied = parsed.copyWith(isApplied: true);
      _detectedPayments.insert(0, applied);
      if (_detectedPayments.length > 50) {
        _detectedPayments.removeRange(50, _detectedPayments.length);
      }
      await addTransaction(
        accountId: applied.matchedAccountId!,
        type: TransactionType.expense,
        originalAmount: applied.amount,
        originalCurrency: applied.currency,
        categoryId: applied.categoryId,
        categoryName: applied.categoryName,
        subcategory: applied.subcategory,
        note: '${applied.sourceLabel}: ${applied.merchant}',
        date: applied.detectedAt,
      );
      await _persistDetected();
      return applied;
    } else {
      _detectedPayments.insert(0, parsed);
      if (_detectedPayments.length > 50) {
        _detectedPayments.removeRange(50, _detectedPayments.length);
      }
      notifyListeners();
      await _persistDetected();
      return parsed;
    }
  }

  Future<void> approveDetectedPayment(
    String detectedId, {
    String? overrideAccountId,
  }) async {
    final idx = _detectedPayments.indexWhere((d) => d.id == detectedId);
    if (idx == -1) return;
    final det = _detectedPayments[idx];
    if (det.isApplied) return;

    final targetAccountId =
        overrideAccountId ?? det.matchedAccountId ?? defaultAccount?.id;
    if (targetAccountId == null) return;

    _detectedPayments[idx] = det.copyWith(
      isApplied: true,
      matchedAccountId: targetAccountId,
    );

    await addTransaction(
      accountId: targetAccountId,
      type: TransactionType.expense,
      originalAmount: det.amount,
      originalCurrency: det.currency,
      categoryId: det.categoryId,
      categoryName: det.categoryName,
      subcategory: det.subcategory,
      note: '${det.sourceLabel}: ${det.merchant}',
      date: det.detectedAt,
    );
    await _persistDetected();
  }

  Future<void> dismissDetectedPayment(String detectedId) async {
    _detectedPayments.removeWhere((d) => d.id == detectedId);
    notifyListeners();
    await _persistDetected();
  }

  String exportBackupJson() {
    final data = {
      'version': 2,
      'exportedAt': DateTime.now().toIso8601String(),
      'settings': _settings.toJson(),
      'accounts': _accounts.map((e) => e.toJson()).toList(),
      'categories': _categories.map((e) => e.toJson()).toList(),
      'transactions': _transactions.map((e) => e.toJson()).toList(),
      'recurringPayments': _recurringPayments.map((e) => e.toJson()).toList(),
      'budgets': _budgets.map((e) => e.toJson()).toList(),
      'loans': _loans.map((e) => e.toJson()).toList(),
      'savedPeople': _savedPeople,
    };
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  Future<bool> importBackupJson(String jsonString) async {
    try {
      final map = jsonDecode(jsonString) as Map<String, dynamic>;
      if (map['settings'] != null) {
        _settings = UserSettingsModel.fromJson(
          map['settings'] as Map<String, dynamic>,
        );
      }
      if (map['accounts'] != null) {
        _accounts = (map['accounts'] as List<dynamic>)
            .map((e) => AccountModel.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      if (map['categories'] != null) {
        _categories = (map['categories'] as List<dynamic>)
            .map((e) => CategoryModel.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      if (map['transactions'] != null) {
        _transactions = (map['transactions'] as List<dynamic>)
            .map((e) => TransactionModel.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      if (map['recurringPayments'] != null) {
        _recurringPayments = (map['recurringPayments'] as List<dynamic>)
            .map(
              (e) => RecurringPaymentModel.fromJson(e as Map<String, dynamic>),
            )
            .toList();
      }
      if (map['budgets'] != null) {
        _budgets = (map['budgets'] as List<dynamic>)
            .map((e) => BudgetLimitModel.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      if (map['loans'] != null) {
        _loans = (map['loans'] as List<dynamic>)
            .map((e) => LoanModel.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      if (map['savedPeople'] != null) {
        _savedPeople = (map['savedPeople'] as List<dynamic>)
            .map((e) => e.toString())
            .toList();
      }
      _rebuildAccountIndex();
      _rebuildCategoryIndex();
      _transactions.sort((a, b) => b.date.compareTo(a.date));
      _migrateLegacyDualCurrencyBalances(persist: false);
      notifyListeners();
      await _persistAll();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> exportBackupJsonToFile() async {
    try {
      final now = DateTime.now();
      final dateStr =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final fileName = 'finanzas_respaldo_$dateStr.json';
      final content = exportBackupJson();

      final saved = await _detectorChannel.invokeMethod<bool>(
        'saveJsonFile',
        <String, dynamic>{'fileName': fileName, 'content': content},
      );
      return saved ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool?> importBackupJsonFromFile() async {
    try {
      final jsonContent = await _detectorChannel.invokeMethod<String>(
        'openJsonFile',
      );
      if (jsonContent == null || jsonContent.trim().isEmpty) {
        return null; // User cancelled picker
      }
      return await importBackupJson(jsonContent);
    } catch (_) {
      return false;
    }
  }
}
