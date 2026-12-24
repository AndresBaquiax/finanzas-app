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
    expect(card.balanceGtq, closeTo(980.0, 0.01));
    expect(card.currentBalanceUsd, closeTo(19.60, 0.01));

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
    expect(store.getAccountById(cardId)!.balanceGtq, closeTo(880.0, 0.01));

    final paidUsd = await store.payCreditCardFromAccount(
      creditAccountId: cardId,
      sourceAccountId: debitId,
      amountInPayCurrency: 19.60,
      payCurrency: 'USD',
    );
    expect(paidUsd, isTrue);
    card = store.getAccountById(cardId)!;
    expect(card.currentBalanceUsd, closeTo(0.0, 0.01));
    expect(card.balanceGtq, closeTo(880.0, 0.01));
    expect(store.getAccountById(debitId)!.currentBalance, closeTo(10750.0 - 19.60 * 7.75, 0.01));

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
    expect(card.currentBalance, closeTo(880.0 + 20.0 * 7.75, 0.01));

    // Change exchange rate to 8.00 and verify USD tx + card balance update automatically
    await store.updateSettings(store.settings.copyWith(usdToGtqRate: 8.0));
    card = store.getAccountById(cardId)!;
    expect(card.currentBalance, closeTo(880.0 + 20.0 * 8.0, 0.01));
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

  test('Credit card installments only bill monthly cuota at cutoff, expenses, and budgets', () async {
    SharedPreferences.setMockInitialValues({});
    final store = FinanceStore();
    await store.init();

    await store.saveAccount(
      name: 'Débito',
      description: '',
      type: AccountType.debit,
      initialBalance: 10000.0,
      colorValue: 0xFF1D4ED8,
      emoji: '🏦',
      isDefault: false,
    );
    await store.saveAccount(
      name: 'Visa Cuotas',
      description: '',
      type: AccountType.credit,
      initialBalance: 0.0,
      colorValue: 0xFF1E293B,
      emoji: '💳',
      isDefault: true,
      creditLimit: 15000.0,
      cutoffDay: 15,
      isDualCurrency: true,
    );

    final debitId = store.accounts[0].id;
    final cardId = store.accounts[1].id;

    // 1. Register Q1,200 in 12 cuotas (Q100/mes) on Dec 5, 2026 (before Dec 15 cutoff and before Dec 9 payment)
    await store.addTransaction(
      accountId: cardId,
      type: TransactionType.expense,
      originalAmount: 1200.0,
      originalCurrency: 'GTQ',
      categoryId: 'cat_compras',
      categoryName: 'Compras',
      subcategory: 'Electrónica',
      note: 'Compra 12 cuotas',
      date: DateTime(2026, 12, 5, 10, 0),
      installmentsTotal: 12,
    );

    // Also register $120 USD in 12 cuotas ($10/mes) on Dec 5, 2026
    await store.addTransaction(
      accountId: cardId,
      type: TransactionType.expense,
      originalAmount: 120.0,
      originalCurrency: 'USD',
      categoryId: 'cat_compras',
      categoryName: 'Compras',
      subcategory: 'Electrónica',
      note: 'Compra USD 12 cuotas',
      date: DateTime(2026, 12, 5, 10, 5),
      installmentsTotal: 12,
    );

    var card = store.getAccountById(cardId)!;
    expect(card.balanceGtq, closeTo(1200.0, 0.01));
    expect(card.currentBalanceUsd, closeTo(120.0, 0.01));

    // Before Dec 15 cutoff (Dec 12): nothing billed yet at cutoff or today (all 12 cuotas are future)
    final beforeCutoff = store.getCardCutoffBalances(
      card,
      now: DateTime(2026, 12, 12),
    );
    expect(beforeCutoff.gtq, closeTo(0.0, 0.01));
    expect(beforeCutoff.usd, closeTo(0.0, 0.01));
    final beforeCutoffPayable = store.getCardPayableBalances(
      card,
      now: DateTime(2026, 12, 12),
    );
    expect(beforeCutoffPayable.todayGtq, closeTo(0.0, 0.01));
    expect(beforeCutoffPayable.todayUsd, closeTo(0.0, 0.01));

    // At/after Dec 15 cutoff (Dec 16): only 1st cuota (Q100 and $10), NOT full Q1,200 / $120
    final firstCutoff = store.getCardCutoffBalances(
      card,
      now: DateTime(2026, 12, 16),
    );
    expect(firstCutoff.gtq, closeTo(100.0, 0.01));
    expect(firstCutoff.usd, closeTo(10.0, 0.01));
    final firstCutoffPayable = store.getCardPayableBalances(
      card,
      now: DateTime(2026, 12, 16),
    );
    expect(firstCutoffPayable.todayGtq, closeTo(100.0, 0.01));
    expect(firstCutoffPayable.todayUsd, closeTo(10.0, 0.01));

    // Period expenses and budgets also count only the monthly cuota per cycle
    await store.saveBudgetLimit(
      name: 'Límite Tarjeta',
      monthlyLimit: 500.0,
      accountId: cardId,
      colorValue: 0xFF1D4ED8,
      emoji: '💳',
    );
    final budget = store.budgets.first;

    final cycle1 = store.computeCutoffCycleRange(
      15,
      reference: DateTime(2026, 12, 10),
    ); // Nov 15 - Dec 14
    final cycle2 = store.computeCutoffCycleRange(
      15,
      reference: DateTime(2026, 12, 20),
    ); // Dec 15 - Jan 14
    final cycle13 = store.computeCutoffCycleRange(
      15,
      reference: DateTime(2027, 12, 10),
    ); // Nov 15 - Dec 14 2027 (after 12 cuotas)

    final expectedMonthlyPrimary = 100.0 + 10.0 * store.settings.usdToGtqRate;
    expect(
      store.totalExpenses(accountId: cardId, range: cycle1),
      closeTo(expectedMonthlyPrimary, 0.01),
    );
    expect(
      store.totalExpenses(accountId: cardId, range: cycle2),
      closeTo(expectedMonthlyPrimary, 0.01),
    );
    expect(
      store.totalExpenses(accountId: cardId, range: cycle13),
      closeTo(0.0, 0.01),
    );
    expect(
      store.totalExpenses(accountId: cardId),
      closeTo(expectedMonthlyPrimary * 12, 0.01),
    );
    expect(
      store.calculateBudgetSpent(budget, range: cycle1),
      closeTo(expectedMonthlyPrimary, 0.01),
    );
    expect(
      store.calculateBudgetSpent(budget, range: cycle2),
      closeTo(expectedMonthlyPrimary, 0.01),
    );

    // 2. Pay Q100 GTQ and $10 USD (simulated on Dec 20)
    await store.payCreditCardFromAccount(
      creditAccountId: cardId,
      sourceAccountId: debitId,
      amountInPayCurrency: 100.0,
      payCurrency: 'GTQ',
    );
    await store.payCreditCardFromAccount(
      creditAccountId: cardId,
      sourceAccountId: debitId,
      amountInPayCurrency: 10.0,
      payCurrency: 'USD',
    );

    card = store.getAccountById(cardId)!;
    expect(card.balanceGtq, closeTo(1100.0, 0.01));
    expect(card.currentBalanceUsd, closeTo(110.0, 0.01));
    expect(card.isPaidThisCycle, isTrue);

    // After paying Dec cutoff, Dec cutoff remaining should be 0 (tested at Dec 20)
    // Note: payCreditCardFromAccount uses DateTime.now(), which is Dec 2026 in this environment;
    // verify cutoff balance on Jan 16 (2nd cutoff) bills cuota 2 (Q100 and $10).
    final secondCutoff = store.getCardCutoffBalances(
      card,
      now: DateTime(2027, 1, 16),
    );
    expect(secondCutoff.gtq, closeTo(100.0, 0.01));
    expect(secondCutoff.usd, closeTo(10.0, 0.01));

    // 3. Test paying off entire card ("Saldo al día") followed by a regular purchase
    await store.payCreditCardFromAccount(
      creditAccountId: cardId,
      sourceAccountId: debitId,
      amountInPayCurrency: 1100.0,
      payCurrency: 'GTQ',
    );
    await store.addTransaction(
      accountId: cardId,
      type: TransactionType.expense,
      originalAmount: 250.0,
      originalCurrency: 'GTQ',
      categoryId: 'cat_alimentacion',
      categoryName: 'Alimentación',
      subcategory: 'Restaurantes',
      note: 'Cena nueva',
      date: DateTime(2027, 1, 10),
    );
    card = store.getAccountById(cardId)!;
    final afterFullPayoffAndNewPurchase = store.getCardCutoffBalances(
      card,
      now: DateTime(2027, 1, 16),
    );
    expect(afterFullPayoffAndNewPurchase.gtq, closeTo(250.0, 0.01));
  });

  testWidgets('CardPaymentsScreen and DashboardScreen display cuota amount at cutoff', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = FinanceStore();
    await store.init();

    await store.saveAccount(
      name: 'Débito',
      description: '',
      type: AccountType.debit,
      initialBalance: 5000.0,
      colorValue: 0xFF1D4ED8,
      emoji: '🏦',
      isDefault: false,
    );
    await store.saveAccount(
      name: 'Tarjeta Corte',
      description: '',
      type: AccountType.credit,
      initialBalance: 0.0,
      colorValue: 0xFF1E293B,
      emoji: '💳',
      isDefault: true,
      creditLimit: 10000.0,
      cutoffDay: 1,
    );

    final now = DateTime.now();
    // Transaction on day 1 of current month (at/before cutoffDay 1 of current month,
    // so lastCutoff is >= tx.date and 1 cuota is billed at cutoff).
    await store.addTransaction(
      accountId: store.accounts[1].id,
      type: TransactionType.expense,
      originalAmount: 1200.0,
      originalCurrency: 'GTQ',
      categoryId: 'cat_compras',
      categoryName: 'Compras',
      subcategory: 'Ropa',
      note: 'Compra en cuotas',
      date: DateTime(now.year, now.month, 1, 9, 0),
      installmentsTotal: 12,
    );

    await tester.pumpWidget(FinanzasApp(store: store));
    await tester.pumpAndSettle();

    // Scroll to transaction list and verify Dashboard shows Cuota 1/12 and Q100.00 in scoped view
    await tester.scrollUntilVisible(
      find.textContaining('Cuota 1/12'),
      300.0,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Cuota 1/12'), findsOneWidget);
    expect(find.textContaining('100.00'), findsWidgets);

    // Scroll back up to tap Pagar tarjetas
    await tester.scrollUntilVisible(
      find.text('Pagar tarjetas'),
      -300.0,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Open CardPaymentsScreen and verify both Saldo al corte and Saldo al día
    // exclude the 11 unbilled future cuotas (showing Q100.00 instead of Q1,200.00).
    await tester.tap(find.text('Pagar tarjetas'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pagar saldo al corte (Q100.00)'), findsOneWidget);
    expect(find.textContaining('Pagar saldo al día (Q100.00)'), findsOneWidget);
  });

  test('USD loans, USD transfers, and deleted card payments preserve dual-currency and cycle state', () async {
    SharedPreferences.setMockInitialValues({});
    final store = FinanceStore();
    await store.init();

    await store.saveAccount(
      name: 'Débito',
      description: '',
      type: AccountType.debit,
      initialBalance: 10000.0,
      colorValue: 0xFF1D4ED8,
      emoji: '🏦',
      isDefault: false,
    );
    final now = DateTime.now();
    await store.saveAccount(
      name: 'Visa Dúo',
      description: '',
      type: AccountType.credit,
      initialBalance: 0.0,
      colorValue: 0xFF1E293B,
      emoji: '💳',
      isDefault: true,
      creditLimit: 15000.0,
      cutoffDay: now.day,
      isDualCurrency: true,
    );

    final debitId = store.accounts[0].id;
    final cardId = store.accounts[1].id;

    // 1. USD Loan on dual-currency card: should increase currentBalanceUsd ($100), NOT balanceGtq (Q0)
    await store.saveLoan(
      kind: LoanKind.lent,
      personName: 'Ana',
      principalAmount: 100.0,
      currency: 'USD',
      accountId: cardId,
      affectAccountBalance: true,
    );
    var card = store.getAccountById(cardId)!;
    expect(card.balanceGtq, closeTo(0.0, 0.01));
    expect(card.currentBalanceUsd, closeTo(100.0, 0.01));

    // Register $40 USD payment to dual-currency card -> currentBalanceUsd becomes $60, balanceGtq stays 0
    await store.registerLoanPayment(
      loanId: store.loans.first.id,
      amount: 40.0,
      accountId: cardId,
    );
    card = store.getAccountById(cardId)!;
    expect(card.balanceGtq, closeTo(0.0, 0.01));
    expect(card.currentBalanceUsd, closeTo(60.0, 0.01));

    // Deleting the loan payment transaction should restore currentBalanceUsd to $100, balanceGtq stays 0
    final lpayTx = store.transactions.firstWhere((t) => t.id.startsWith('tx_lpay'));
    await store.deleteTransaction(lpayTx.id);
    card = store.getAccountById(cardId)!;
    expect(card.balanceGtq, closeTo(0.0, 0.01));
    expect(card.currentBalanceUsd, closeTo(100.0, 0.01));

    // 2. USD transfer from debit to dual-currency card and deletion
    await store.addTransaction(
      accountId: debitId,
      targetAccountId: cardId,
      type: TransactionType.transfer,
      originalAmount: 20.0,
      originalCurrency: 'USD',
      categoryId: 'cat_transfer',
      categoryName: 'Transferencia',
      subcategory: 'Abono',
      note: 'Transfer USD',
      date: DateTime.now(),
    );
    card = store.getAccountById(cardId)!;
    expect(card.balanceGtq, closeTo(0.0, 0.01));
    expect(card.currentBalanceUsd, closeTo(80.0, 0.01));

    final trfTx = store.transactions.firstWhere((t) => t.id.startsWith('tx_trf'));
    await store.deleteTransaction(trfTx.id);
    card = store.getAccountById(cardId)!;
    expect(card.balanceGtq, closeTo(0.0, 0.01));
    expect(card.currentBalanceUsd, closeTo(100.0, 0.01));

    // 3. Pay cutoff in USD -> isPaidThisCycle becomes true; deleting payment resets isPaidThisCycle to false
    await store.payCreditCardFromAccount(
      creditAccountId: cardId,
      sourceAccountId: debitId,
      amountInPayCurrency: 100.0,
      payCurrency: 'USD',
      markCutoffPaid: true,
    );
    card = store.getAccountById(cardId)!;
    expect(card.isPaidThisCycle, isTrue);
    expect(card.currentBalanceUsd, closeTo(0.0, 0.01));

    final payTx = store.transactions.firstWhere((t) => t.id.startsWith('tx_pay'));
    await store.deleteTransaction(payTx.id);
    card = store.getAccountById(cardId)!;
    expect(card.currentBalanceUsd, closeTo(100.0, 0.01));
    expect(card.isPaidThisCycle, isFalse);
  });

  testWidgets('RecurringPaymentsScreen does not count transfers as recurring expenses', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = FinanceStore();
    await store.init();

    await store.saveAccount(
      name: 'Débito',
      description: '',
      type: AccountType.debit,
      initialBalance: 5000.0,
      colorValue: 0xFF1D4ED8,
      emoji: '🏦',
      isDefault: true,
    );
    await store.saveAccount(
      name: 'Ahorro',
      description: '',
      type: AccountType.savings,
      initialBalance: 1000.0,
      colorValue: 0xFF0F766E,
      emoji: '🐷',
      isDefault: false,
    );

    await store.saveRecurringPayment(
      name: 'Internet',
      amount: 300.0,
      currency: 'GTQ',
      accountId: store.accounts[0].id,
      categoryId: 'cat_servicios',
      categoryName: 'Servicios',
      subcategory: 'Internet',
      billingDay: 28,
      autoDebit: false,
    );
    await store.saveRecurringPayment(
      name: 'Ahorro Mensual',
      amount: 500.0,
      currency: 'GTQ',
      accountId: store.accounts[0].id,
      targetAccountId: store.accounts[1].id,
      categoryId: 'cat_transfer',
      categoryName: 'Transferencia',
      subcategory: 'Automática',
      billingDay: 28,
      autoDebit: false,
      isTransfer: true,
    );

    await tester.pumpWidget(FinanzasApp(store: store));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Recurrentes'));
    await tester.pumpAndSettle();

    // Total recurring expenses should be Q300.00 (Internet only), NOT Q800.00
    expect(find.text('-Q300.00'), findsWidgets);
    expect(find.text('-Q800.00'), findsNothing);
  });

  testWidgets('Automatic cashback deduction per currency in CardPaymentsScreen and payCreditCardFromAccount', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = FinanceStore();
    await store.init();

    await store.saveAccount(
      name: 'Débito Principal',
      description: '',
      type: AccountType.debit,
      initialBalance: 5000.0,
      colorValue: 0xFF1D4ED8,
      emoji: '🏦',
      isDefault: false,
    );
    await store.saveAccount(
      name: 'Dúo Cashback',
      description: '',
      type: AccountType.credit,
      initialBalance: 0.0,
      colorValue: 0xFF1E293B,
      emoji: '💳',
      isDefault: true,
      creditLimit: 15000.0,
      cutoffDay: DateTime.now().day,
      isDualCurrency: true,
      hasCashback: true,
      defaultCashbackPercent: 5.0,
    );

    final debitId = store.accounts[0].id;
    final cardId = store.accounts[1].id;
    final now = DateTime.now();

    // Spend Q1,000 GTQ (5% = Q50 cashback GTQ) and $100 USD (5% = $5 cashback USD)
    await store.addTransaction(
      accountId: cardId,
      type: TransactionType.expense,
      originalAmount: 1000.0,
      originalCurrency: 'GTQ',
      categoryId: 'cat_compras',
      categoryName: 'Compras',
      subcategory: 'Ropa',
      note: 'Compra Q',
      date: DateTime(now.year, now.month, now.day, 8, 0),
    );
    await store.addTransaction(
      accountId: cardId,
      type: TransactionType.expense,
      originalAmount: 100.0,
      originalCurrency: 'USD',
      categoryId: 'cat_compras',
      categoryName: 'Compras',
      subcategory: 'Ropa',
      note: 'Compra USD',
      date: DateTime(now.year, now.month, now.day, 8, 5),
    );

    var card = store.getAccountById(cardId)!;
    expect(card.cashbackGtq, closeTo(50.0, 0.01));
    expect(card.accumulatedCashbackUsd, closeTo(5.0, 0.01));

    final payable = store.getCardPayableBalances(card);
    expect(payable.cutoffGtq, closeTo(950.0, 0.01));
    expect(payable.todayGtq, closeTo(950.0, 0.01));
    expect(payable.cutoffUsd, closeTo(95.0, 0.01));
    expect(payable.todayUsd, closeTo(95.0, 0.01));

    await tester.pumpWidget(FinanzasApp(store: store));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pagar tarjetas'));
    await tester.pumpAndSettle();

    // GTQ view shows Q950.00 (without Q50 cashback) and NO manual "Liquidar todo" button
    expect(find.textContaining('Pagar saldo al corte (Q950.00)'), findsOneWidget);
    expect(find.text('Liquidar todo'), findsNothing);

    // Switch to USD and verify $95.00 (without $5 cashback)
    await tester.tap(find.text('Dólares (\$)').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Pagar saldo al corte (\$95.00)'), findsOneWidget);

    // Pay GTQ net amount (Q950.00) -> auto-applies Q50.00 GTQ cashback, leaving USD $5.00 cashback intact
    await store.payCreditCardFromAccount(
      creditAccountId: cardId,
      sourceAccountId: debitId,
      amountInPayCurrency: 950.0,
      payCurrency: 'GTQ',
      markCutoffPaid: true,
    );
    card = store.getAccountById(cardId)!;
    expect(card.balanceGtq, closeTo(0.0, 0.01));
    expect(card.cashbackGtq, closeTo(0.0, 0.01));
    expect(card.currentBalanceUsd, closeTo(100.0, 0.01));
    expect(card.accumulatedCashbackUsd, closeTo(5.0, 0.01));
    expect(store.getAccountById(debitId)!.currentBalance, closeTo(4050.0, 0.01));

    // Pay USD net amount ($95.00) -> auto-applies $5.00 USD cashback, zeroing USD debt
    await store.payCreditCardFromAccount(
      creditAccountId: cardId,
      sourceAccountId: debitId,
      amountInPayCurrency: 95.0,
      payCurrency: 'USD',
      markCutoffPaid: true,
    );
    card = store.getAccountById(cardId)!;
    expect(card.currentBalanceUsd, closeTo(0.0, 0.01));
    expect(card.accumulatedCashbackUsd, closeTo(0.0, 0.01));
    expect(
      store.getAccountById(debitId)!.currentBalance,
      closeTo(4050.0 - 95.0 * 7.75, 0.01),
    );
  });

  testWidgets('LoansScreen hides settled loans in Historial and filters summary by person; BudgetsScreen uses card cutoff', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = FinanceStore();
    await store.init();

    final now = DateTime.now();
    await store.saveAccount(
      name: 'Tarjeta Corte 1',
      description: '',
      type: AccountType.credit,
      initialBalance: 0.0,
      colorValue: 0xFF1E293B,
      emoji: '💳',
      isDefault: true,
      creditLimit: 7000.0,
      cutoffDay: 1,
    );
    await store.saveBudgetLimit(
      name: 'Límite Tarjeta',
      monthlyLimit: 2000.0,
      accountId: store.accounts[0].id,
      colorValue: 0xFF1D4ED8,
      emoji: '💳',
    );
    await store.addTransaction(
      accountId: store.accounts[0].id,
      type: TransactionType.expense,
      originalAmount: 1645.02, // 3 x 548.34
      originalCurrency: 'GTQ',
      categoryId: 'cat_compras',
      categoryName: 'Compras',
      subcategory: 'General',
      note: 'Compra 3 cuotas',
      date: DateTime(now.year, now.month, 2, 10, 0),
      installmentsTotal: 3,
    );

    // Loans: Mamita has 1 settled (Q110) and 1 active (Q138); Frank has 1 active (Q130)
    await store.saveLoan(
      kind: LoanKind.lent,
      personName: 'Mamita',
      concept: 'Pasaje xelabus',
      principalAmount: 110.0,
      currency: 'GTQ',
    );
    await store.registerLoanPayment(
      loanId: store.loans.first.id,
      amount: 110.0,
    );
    await store.saveLoan(
      kind: LoanKind.lent,
      personName: 'Mamita',
      concept: 'Compras Montblanc',
      principalAmount: 138.0,
      currency: 'GTQ',
    );
    await store.saveLoan(
      kind: LoanKind.lent,
      personName: 'Frank',
      concept: 'Xelabus Pasaje',
      principalAmount: 130.0,
      currency: 'GTQ',
      accountId: store.accounts[0].id,
      affectAccountBalance: true,
    );

    await tester.pumpWidget(FinanzasApp(store: store));
    await tester.pumpAndSettle();

    // Loan still counts on the card's debt (1645.02 + 130.0),
    // but is excluded from BudgetsScreen (only 1 cuota Q548.34).
    expect(store.accounts[0].currentBalance, closeTo(1775.02, 0.01));

    // Verify BudgetsScreen counts only 1 cuota (Q548.34), not Q1,645.02 and not the Q130 loan
    await tester.tap(find.text('Límites'));
    await tester.pumpAndSettle();
    expect(find.text('Q548.34'), findsOneWidget);
    expect(find.text('Q1,645.02'), findsNothing);
    expect(find.text('Q678.34'), findsNothing);

    // Verify LoansScreen: global summary shows Q268.00 and 2 activos; settled loan hidden in Todos
    await tester.tap(find.text('Préstamos'));
    await tester.pumpAndSettle();
    expect(find.text('Q268.00'), findsOneWidget);
    expect(find.text('2 activos'), findsOneWidget);
    expect(find.text('Pasaje xelabus'), findsNothing);
    expect(find.text('Historial (1)'), findsOneWidget);

    // Select Mamita -> summary updates to Q138.00 and 1 activos
    await tester.tap(find.text('👤 Mamita'));
    await tester.pumpAndSettle();
    expect(find.text('Q138.00'), findsWidgets);
    expect(find.text('1 activos'), findsOneWidget);
    expect(find.text('Frank'), findsNothing);

    // Open Historial tab -> shows the settled loan for Mamita
    await tester.tap(find.text('Historial (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Pasaje xelabus'), findsOneWidget);
    expect(find.text('Saldado'), findsOneWidget);
  });
}
