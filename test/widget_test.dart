import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:finanzas_app/main.dart';
import 'package:finanzas_app/models/account_model.dart';
import 'package:finanzas_app/models/loan_model.dart';
import 'package:finanzas_app/models/transaction_model.dart';
import 'package:finanzas_app/services/finance_store.dart';

void main() {
  testWidgets(
    'All screens and forms render without overflow on 360px mobile width',
    (WidgetTester tester) async {
      // Exact 360px logical width like Huawei LIO L29
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final store = FinanceStore();
      await store.init();

      await tester.pumpWidget(FinanzasApp(store: store));
      await tester.pumpAndSettle();

      // Open New Account screen from empty state
      await tester.tap(find.text('Crear cuenta'));
      await tester.pumpAndSettle();

      // Switch to Ahorro
      await tester.tap(find.text('Ahorro'));
      await tester.pumpAndSettle();

      // Switch to Crédito (this previously caused RenderFlex overflow at 328px!)
      await tester.tap(find.text('Crédito'));
      await tester.pumpAndSettle();

      // Close New Account screen
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      // Create accounts & data programmatically and verify all tabs at 360px width
      await store.saveAccount(
        name: 'Tarjeta Visa Dúo',
        description: 'Uso general',
        type: AccountType.credit,
        initialBalance: 0,
        colorValue: 0xFF1E293B,
        emoji: '💳',
        isDefault: true,
        creditLimit: 10000,
        cutoffDay: 20,
        isPaidThisCycle: false,
        isDualCurrency: true,
        hasCashback: true,
        defaultCashbackPercent: 1.0,
        cardLast4Digits: '4521',
        cashbackRules: const [
          CashbackRule(
            id: 'cb_1',
            categoryId: 'cat_alimentacion',
            categoryName: 'Alimentación',
            subcategory: null,
            percentage: 5.0,
          ),
          CashbackRule(
            id: 'cb_2',
            categoryId: 'cat_transporte',
            categoryName: 'Transporte',
            subcategory: 'Gasolina',
            percentage: 3.0,
          ),
        ],
      );
      await store.saveAccount(
        name: 'Tarjeta Gasolina 7%',
        description: 'Cashback gasolina',
        type: AccountType.credit,
        initialBalance: 0,
        colorValue: 0xFF1D4ED8,
        emoji: '⛽',
        isDefault: false,
        creditLimit: 8000,
        cutoffDay: 15,
        isPaidThisCycle: false,
        isDualCurrency: false,
        hasCashback: true,
        defaultCashbackPercent: 1.0,
        cardLast4Digits: '8899',
        cashbackRules: const [
          CashbackRule(
            id: 'cb_3',
            categoryId: 'cat_transporte',
            categoryName: 'Transporte',
            subcategory: 'Gasolina',
            percentage: 7.0,
          ),
        ],
      );
      await store.saveAccount(
        name: 'Ahorro Personal',
        description: 'Fondo',
        type: AccountType.savings,
        initialBalance: 5000,
        colorValue: 0xFF0F766E,
        emoji: '🐷',
        isDefault: false,
        annualInterestRate: 5.0,
      );

      // Spend Q200 on Alimentación -> Restaurantes with Card 1 (5% cashback = Q10, full charge Q200)
      await store.addTransaction(
        accountId: store.accounts[0].id,
        type: TransactionType.expense,
        originalAmount: 200.0,
        originalCurrency: 'GTQ',
        categoryId: 'cat_alimentacion',
        categoryName: 'Alimentación',
        subcategory: 'Restaurantes',
        note: 'Cena',
        date: DateTime.now(),
        installmentsTotal: 1,
      );
      expect(store.accounts[0].currentBalance, closeTo(200.0, 0.01));
      expect(store.accounts[0].accumulatedCashback, closeTo(10.0, 0.01));

      // Spend Q300 on Gasolina with Card 2 (7% cashback = Q21, full charge Q300)
      await store.addTransaction(
        accountId: store.accounts[1].id,
        type: TransactionType.expense,
        originalAmount: 300.0,
        originalCurrency: 'GTQ',
        categoryId: 'cat_transporte',
        categoryName: 'Transporte',
        subcategory: 'Gasolina',
        note: 'Tanque lleno',
        date: DateTime.now(),
        installmentsTotal: 1,
      );
      expect(store.accounts[1].currentBalance, closeTo(300.0, 0.01));
      expect(store.accounts[1].accumulatedCashback, closeTo(21.0, 0.01));

      // Test automatic Google Wallet detection on card 4521 (Q100 at McDonald's -> 5% cashback = Q5, full charge +Q100)
      final walletDet = await store.processRawPaymentMessage(
        source: 'google_wallet',
        title: 'McDonald\'s',
        body: 'Q100.00 con Visa •••• 4521 en McDonald\'s',
      );
      expect(walletDet, isNotNull);
      expect(walletDet!.isApplied, isTrue);
      expect(walletDet.categoryId, 'cat_alimentacion');
      expect(store.accounts[0].currentBalance, closeTo(300.0, 0.01));
      expect(store.accounts[0].accumulatedCashback, closeTo(15.0, 0.01));

      // Test automatic Bank SMS detection on card 8899 (Q100 at Gasolinera Shell -> 7% cashback = Q7, full charge +Q100)
      final smsDet = await store.processRawPaymentMessage(
        source: 'bank_sms',
        title: 'BI',
        body:
            'BI: Se realizo un consumo por Q.100.00 en GASOLINERA SHELL con tarjeta *8899',
      );
      expect(smsDet, isNotNull);
      expect(smsDet!.isApplied, isTrue);
      expect(smsDet.subcategory, 'Gasolina');
      expect(store.accounts[1].currentBalance, closeTo(400.0, 0.01));
      expect(store.accounts[1].accumulatedCashback, closeTo(28.0, 0.01));

      // Test Banco GTC SMS format with "¤." currency symbol and "con la cuenta 4521"
      final gtcDet = await store.processRawPaymentMessage(
        source: 'bank_sms',
        title: 'Banco GTC',
        body:
            'BANCO GTC: Consumo tarjeta credito con la cuenta 4521 No. autorizacion: 00004971 Monto: ¤. 3.59 Localidad: STEAMGAMES.COM 4259522 BELLEVUE US\nBANCO GTC: Consumo tarjeta credito con la cuenta 4521 No. autorizacion: 00004971 Monto: ¤. 3.59 Localidad: STEAMGAMES.COM 4259522 BELLEVUE US',
      );
      expect(gtcDet, isNotNull);
      expect(gtcDet!.isApplied, isTrue);
      expect(gtcDet.amount, closeTo(3.59, 0.01));
      expect(gtcDet.currency, 'USD');
      expect(gtcDet.cardLast4, '4521');
      expect(gtcDet.categoryId, 'cat_entretenimiento');
      expect(gtcDet.subcategory, 'Videojuegos');
      await store.saveBudgetLimit(
        name: 'Salidas del mes',
        monthlyLimit: 1000,
        categoryId: 'cat_alimentacion',
        subcategory: 'Restaurantes',
        colorValue: 0xFF1D4ED8,
        emoji: '🍽️',
      );
      await store.saveBudgetLimit(
        name: 'Límite Tarjeta Gasolina',
        monthlyLimit: 600,
        accountId: store.accounts[1].id,
        categoryId: null,
        subcategory: null,
        colorValue: 0xFF1D4ED8,
        emoji: '⛽',
      );
      // Card 2 has Q300 + Q100 = Q400 in expenses
      expect(
        store.calculateBudgetSpent(store.budgets.last),
        closeTo(400.0, 0.01),
      );
      await store.saveRecurringPayment(
        name: 'Internet Residencial',
        amount: 350,
        currency: 'GTQ',
        accountId: store.accounts.first.id,
        categoryId: 'cat_servicios',
        categoryName: 'Servicios',
        subcategory: 'Internet',
        billingDay: 15,
        autoDebit: true,
      );

      // Save a recurring Salary income with Quincena & End of Month:
      // Base Q8,000 -> Quincena (50% = Q4,000), Fin de Mes (50% Q4,000 + Bono Q250 - ISR Q212.50 = Q4,037.50)
      await store.saveRecurringPayment(
        name: 'Salario Planilla',
        amount: 8000,
        currency: 'GTQ',
        accountId: store.accounts[2].id,
        categoryId: 'cat_salario',
        categoryName: 'Salario',
        subcategory: 'Salario base',
        quincenaDay: 1,
        billingDay: 1,
        autoDebit: true,
        isIncome: true,
        incomeRegime: 'planilla',
        payFrequency: 'quincenal_fin_mes',
        deductionsAndBonoAtEndOfMonth: true,
        hasBonoDeLey: true,
        bonoDeLeyAmount: 250.0,
        calculateIsr: true,
        isrMode: 'sat_gt',
      );
      expect(
        store.recurringPayments.last.quincenaNetAmount,
        closeTo(4000.0, 0.01),
      );
      expect(
        store.recurringPayments.last.endOfMonthNetAmount,
        closeTo(4037.50, 0.01),
      );
      // Both Quincena (Q4,000) and End of Month (Q4,037.50) credited to Savings Account (Q5,000 + Q8,037.50 = Q13,037.50)
      expect(store.accounts[2].currentBalance, closeTo(13037.50, 0.01));

      // Test automatic recurring transfer: Q37.50 from Savings Account to pay down Card 1
      await store.saveRecurringPayment(
        name: 'Abono programado tarjeta',
        amount: 37.50,
        currency: 'GTQ',
        accountId: store.accounts[2].id,
        targetAccountId: store.accounts[0].id,
        categoryId: 'cat_transfer',
        categoryName: 'Transferencia',
        subcategory: 'Automática',
        billingDay: 1,
        autoDebit: true,
        isTransfer: true,
      );
      expect(store.accounts[2].currentBalance, closeTo(13000.0, 0.01));

      // Test Loans: Lend Q500 to Carlos from Savings Account, then receive Q200 payment
      await store.saveLoan(
        kind: LoanKind.lent,
        personName: 'Carlos',
        personEmoji: '👨',
        concept: 'Emergencia',
        principalAmount: 500.0,
        interestPercent: 0.0,
        currency: 'GTQ',
        accountId: store.accounts[2].id,
        installmentsCount: 2,
        affectAccountBalance: true,
      );
      expect(store.accounts[2].currentBalance, closeTo(12500.0, 0.01));
      expect(store.loans.first.remainingAmount, closeTo(500.0, 0.01));

      await store.registerLoanPayment(
        loanId: store.loans.first.id,
        amount: 200.0,
        accountId: store.accounts[2].id,
        note: 'Primer abono',
      );
      expect(store.accounts[2].currentBalance, closeTo(12700.0, 0.01));
      expect(store.loans.first.remainingAmount, closeTo(300.0, 0.01));
      await tester.pumpAndSettle();

      // Filter by credit card on Dashboard
      await tester.tap(find.text('💳 Tarjeta Visa Dúo'));
      await tester.pumpAndSettle();

      // Navigate to Budgets tab and test card-based limit form
      await tester.tap(find.text('Límites'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tarjetas'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nuevo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Por Tarjeta / Cuenta'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      // Navigate to Recurring tab and test opening the Salary/Recurring/Transfer form
      await tester.tap(find.text('Recurrentes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nuevo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ingreso / Salario'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Transferencia'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      // Navigate to Loans tab and test opening the Loan form
      await tester.tap(find.text('Préstamos'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nuevo'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      // Open Settings from the top-left header icon
      await tester.tap(find.byTooltip('Ajustes'));
      await tester.pumpAndSettle();

      // Open Categories Management page
      await tester.tap(find.text('Administrar categorías'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      // Open Google Wallet & Bank SMS Detector page
      await tester.tap(find.text('Google Wallet y SMS Bancarios'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      // Close Settings page
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      // Navigate back to Inicio and open Manage Accounts and Add Transaction
      await tester.tap(find.text('Inicio'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cuentas'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Gasto'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      // Open Card Payments screen and verify 360px layout
      await tester.tap(find.text('Pagar tarjetas'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      // Verify Dashboard scope filter chips and pagination at 360px
      await tester.tap(find.text('Todas'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 6; i++) {
        await store.addTransaction(
          accountId: store.accounts[2].id,
          type: TransactionType.expense,
          originalAmount: 10.0 + i,
          originalCurrency: 'GTQ',
          categoryId: 'cat_compras',
          categoryName: 'Compras',
          subcategory: 'Ropa',
          note: 'PagTest $i',
          date: DateTime.now(),
        );
      }
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byTooltip('Página siguiente'),
        300.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('1-10 de '), findsOneWidget);
      await tester.tap(find.byTooltip('Página siguiente'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Pág. 2/'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Del mes'),
        -300.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Del mes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Completos'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Al corte'));
      await tester.pumpAndSettle();
    },
  );

  test('New features: income edit, cashback settlement, dual-currency debit-only card payment, date range, variable salary', () async {
    SharedPreferences.setMockInitialValues({});
    final store = FinanceStore();
    await store.init();

    // Create a debit account, a savings account, and a dual-currency credit card
    await store.saveAccount(
      name: 'Monetaria Débito',
      description: '',
      type: AccountType.debit,
      initialBalance: 10000.0,
      colorValue: 0xFF1D4ED8,
      emoji: '🏦',
      isDefault: true,
    );
    await store.saveAccount(
      name: 'Cuenta Ahorro',
      description: '',
      type: AccountType.savings,
      initialBalance: 5000.0,
      colorValue: 0xFF0F766E,
      emoji: '🐷',
      isDefault: false,
    );
    await store.saveAccount(
      name: 'G&T Dúo',
      description: '',
      type: AccountType.credit,
      initialBalance: 0.0,
      colorValue: 0xFF1E293B,
      emoji: '💳',
      isDefault: false,
      creditLimit: 15000.0,
      cutoffDay: 10,
      isDualCurrency: true,
      hasCashback: true,
      defaultCashbackPercent: 2.0,
    );

    final debitId = store.accounts[0].id;
    final savingsId = store.accounts[1].id;
    final cardId = store.accounts[2].id;

    // 1. Edit existing income transaction
    await store.addTransaction(
      accountId: debitId,
      type: TransactionType.income,
      originalAmount: 500.0,
      originalCurrency: 'GTQ',
      categoryId: 'cat_salario',
      categoryName: 'Salario',
      subcategory: 'Salario base',
      note: 'Ingreso inicial',
      date: DateTime.now(),
    );
    expect(store.accounts[0].currentBalance, closeTo(10500.0, 0.01));
    final incomeTx = store.transactions.first;
    await store.updateTransaction(
      transactionId: incomeTx.id,
      accountId: debitId,
      originalAmount: 750.0,
      originalCurrency: 'GTQ',
      categoryId: 'cat_salario',
      categoryName: 'Salario',
      subcategory: 'Horas extra',
      note: 'Ingreso editado',
      date: incomeTx.date,
    );
    expect(store.accounts[0].currentBalance, closeTo(10750.0, 0.01));
    expect(store.transactions.first.note, 'Ingreso editado');

    // 2. Cashback full charge + settlement at cutoff
    final now = DateTime.now();
    final beforeCutoff = DateTime(now.year, now.month, 5);
    await store.addTransaction(
      accountId: cardId,
      type: TransactionType.expense,
      originalAmount: 1000.0,
      originalCurrency: 'GTQ',
      categoryId: 'cat_compras',
      categoryName: 'Compras',
      subcategory: 'Ropa',
      note: 'Compra Q',
      date: beforeCutoff,
    );
    await store.addTransaction(
      accountId: cardId,
      type: TransactionType.expense,
      originalAmount: 20.0,
      originalCurrency: 'USD',
      categoryId: 'cat_entretenimiento',
      categoryName: 'Entretenimiento',
      subcategory: 'Videojuegos',
      note: 'Compra USD',
      date: beforeCutoff,
    );
    var card = store.getAccountById(cardId)!;
    // Cashback = 2% of 1000 (20) + 2% of (20*7.75=155) (3.10) = 23.10
    expect(card.balanceGtq, closeTo(1000.0, 0.01));
    expect(card.currentBalanceUsd, closeTo(20.0, 0.01));
    expect(card.accumulatedCashback, closeTo(23.10, 0.01));

    await store.liquidateCardCashback(cardId);
    card = store.getAccountById(cardId)!;
    expect(card.accumulatedCashback, closeTo(0.0, 0.01));
    expect(card.balanceGtq, closeTo(976.90, 0.01));

    // 3 & 4. Paying card: credit-to-credit rejected, savings & debit accepted, GTQ and USD separate
    final creditRejected = await store.payCreditCardFromAccount(
      creditAccountId: cardId,
      sourceAccountId: cardId,
      amountInPayCurrency: 100.0,
      payCurrency: 'GTQ',
    );
    expect(creditRejected, isFalse);

    final paidFromSavings = await store.payCreditCardFromAccount(
      creditAccountId: cardId,
      sourceAccountId: savingsId,
      amountInPayCurrency: 100.0,
      payCurrency: 'GTQ',
    );
    expect(paidFromSavings, isTrue);
    expect(store.getAccountById(savingsId)!.currentBalance, closeTo(4900.0, 0.01));
    expect(store.getAccountById(cardId)!.balanceGtq, closeTo(876.90, 0.01));

    final paidUsd = await store.payCreditCardFromAccount(
      creditAccountId: cardId,
      sourceAccountId: debitId,
      amountInPayCurrency: 20.0,
      payCurrency: 'USD',
    );
    expect(paidUsd, isTrue);
    card = store.getAccountById(cardId)!;
    expect(card.currentBalanceUsd, closeTo(0.0, 0.01));
    expect(card.balanceGtq, closeTo(876.90, 0.01));
    expect(store.getAccountById(debitId)!.currentBalance, closeTo(10750.0 - 155.0, 0.01));

    // 7. Edit an expense transaction + USD exchange rate live update
    await store.addTransaction(
      accountId: cardId,
      type: TransactionType.expense,
      originalAmount: 10.0,
      originalCurrency: 'USD',
      categoryId: 'cat_compras',
      categoryName: 'Compras',
      subcategory: 'Ropa',
      note: 'Compra USD editable',
      date: DateTime.now(),
    );
    final usdExpenseTx = store.transactions.firstWhere((t) => t.note == 'Compra USD editable');
    await store.updateTransaction(
      transactionId: usdExpenseTx.id,
      accountId: cardId,
      originalAmount: 20.0,
      originalCurrency: 'USD',
      categoryId: 'cat_compras',
      categoryName: 'Compras',
      subcategory: 'Ropa',
      note: 'Compra USD editada',
      date: usdExpenseTx.date,
    );
    card = store.getAccountById(cardId)!;
    expect(card.currentBalanceUsd, closeTo(20.0, 0.01));
    expect(card.currentBalance, closeTo(876.90 + 20.0 * 7.75, 0.01));

    // Change exchange rate to 8.00 and verify USD tx + card balance update automatically
    await store.updateSettings(store.settings.copyWith(usdToGtqRate: 8.0));
    card = store.getAccountById(cardId)!;
    expect(card.currentBalance, closeTo(876.90 + 20.0 * 8.0, 0.01));
    final updatedUsdTx = store.transactions.firstWhere((t) => t.id == usdExpenseTx.id);
    expect(updatedUsdTx.amount, closeTo(160.0, 0.01));
    expect(updatedUsdTx.exchangeRateUsed, closeTo(8.0, 0.01));

    // 5. Financial period cutoff_cycle
    await store.updatePeriodConfig(mode: 'cutoff_cycle', financialCutoffDay: 15);
    expect(store.settings.periodMode, 'cutoff_cycle');
    expect(store.settings.financialCutoffDay, 15);

    // 6. Variable salary manual credit
    await store.saveRecurringPayment(
      name: 'Salario Variable',
      amount: 6000.0,
      currency: 'GTQ',
      accountId: debitId,
      categoryId: 'cat_salario',
      categoryName: 'Salario',
      subcategory: 'Salario base',
      billingDay: 30,
      autoDebit: false,
      isIncome: true,
      payFrequency: 'mensual',
      hasBonoDeLey: true,
      bonoDeLeyAmount: 250.0,
      calculateIsr: true,
      isrMode: 'sat_gt',
    );
    final salary = store.recurringPayments.first;
    final balBeforeSalary = store.getAccountById(debitId)!.currentBalance;
    await store.creditRecurringIncome(
      salary.id,
      isQuincena: false,
      customAmount: salary.netEffectiveAmount + 150.0,
    );
    expect(
      store.getAccountById(debitId)!.currentBalance,
      closeTo(balBeforeSalary + salary.netEffectiveAmount + 150.0, 0.01),
    );

    // Legacy dual-currency migration check: simulate pre-update saved JSON
    SharedPreferences.setMockInitialValues({
      'finanzas_accounts_v2': '[{"id":"acc_gtc","name":"Tarjeta GTC","description":"","type":"credit","initialBalance":0.0,"currentBalance":177.5,"colorValue":4280191291,"emoji":"💳","isDefault":true,"creditLimit":7000.0,"cutoffDay":9,"paymentDueDay":5,"isPaidThisCycle":false,"isDualCurrency":true,"hasCashback":false,"defaultCashbackPercent":0.0,"cashbackRules":[],"accumulatedCashback":0.0,"cardLast4Digits":"2171"}]',
      'finanzas_transactions_v2': '[{"id":"tx_1","accountId":"acc_gtc","type":"expense","amount":77.5,"originalAmount":10.0,"originalCurrency":"USD","exchangeRateUsed":7.75,"categoryId":"cat_entretenimiento","categoryName":"Entretenimiento","subcategory":"Videojuegos","note":"Steam","date":"2026-12-01T12:00:00.000"},{"id":"tx_2","accountId":"acc_gtc","type":"expense","amount":100.0,"originalAmount":100.0,"originalCurrency":"GTQ","exchangeRateUsed":1.0,"categoryId":"cat_compras","categoryName":"Compras","subcategory":"Ropa","note":"Tienda","date":"2026-12-02T12:00:00.000"}]',
    });
    final migratedStore = FinanceStore();
    await migratedStore.init();
    final migratedGtc = migratedStore.getAccountById('acc_gtc')!;
    expect(migratedGtc.dualBalancesMigrated, isTrue);
    expect(migratedGtc.currentBalanceUsd, closeTo(10.0, 0.01));
    expect(migratedGtc.balanceGtq, closeTo(100.0, 0.01));

    // Verify cutoff cycle helper adapts to card cutoff day vs principal range
    final cardCutoffRange = migratedStore.computeCutoffCycleRange(
      9,
      reference: DateTime(2026, 12, 8),
    );
    expect(cardCutoffRange.start, DateTime(2026, 11, 9));
    expect(
      DateTime(cardCutoffRange.end.year, cardCutoffRange.end.month, cardCutoffRange.end.day),
      DateTime(2026, 12, 8),
    );
  });
}
