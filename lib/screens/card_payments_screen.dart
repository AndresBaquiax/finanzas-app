import 'package:flutter/material.dart';
import '../models/account_model.dart';
import '../services/finance_store.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/accounts_management_modal.dart';

class CardPaymentsScreen extends StatefulWidget {
  final FinanceStore store;
  final String? initialCardId;

  const CardPaymentsScreen({
    super.key,
    required this.store,
    this.initialCardId,
  });

  static Future<void> show(
    BuildContext context,
    FinanceStore store, {
    String? initialCardId,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CardPaymentsScreen(
          store: store,
          initialCardId: initialCardId,
        ),
      ),
    );
  }

  @override
  State<CardPaymentsScreen> createState() => _CardPaymentsScreenState();
}

class _CardPaymentsScreenState extends State<CardPaymentsScreen> {
  String? _selectedCardId;
  String? _selectedDebitAccountId;
  String _payCurrency = 'GTQ';
  String _paymentOption = 'cutoff'; // 'cutoff', 'today', 'custom'
  final _amountCtrl = TextEditingController();
  final _amountFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _syncSelections(initializeAmount: true);
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _amountFocusNode.dispose();
    super.dispose();
  }

  void _syncSelections({bool initializeAmount = false}) {
    final cards = widget.store.accounts
        .where((a) => a.type == AccountType.credit)
        .toList();
    final debits = widget.store.accounts
        .where((a) => a.type != AccountType.credit)
        .toList();

    if (_selectedCardId == null ||
        !cards.any((c) => c.id == _selectedCardId)) {
      if (widget.initialCardId != null &&
          cards.any((c) => c.id == widget.initialCardId)) {
        _selectedCardId = widget.initialCardId;
      } else if (cards.isNotEmpty) {
        _selectedCardId = cards.first.id;
      } else {
        _selectedCardId = null;
      }
    }

    if (_selectedDebitAccountId == null ||
        !debits.any((d) => d.id == _selectedDebitAccountId)) {
      _selectedDebitAccountId = debits.isNotEmpty ? debits.first.id : null;
    }

    final selectedCard = widget.store.getAccountById(_selectedCardId);
    if (selectedCard != null) {
      if (!selectedCard.isDualCurrency) {
        _payCurrency = widget.store.settings.primaryCurrency;
      } else if (_payCurrency != 'GTQ' && _payCurrency != 'USD') {
        _payCurrency = 'GTQ';
      }
      if (initializeAmount) {
        _applyPresetAmount(selectedCard);
      }
    }
  }

  void _applyPresetAmount(AccountModel card) {
    final payable = widget.store.getCardPayableBalances(card);
    final isUsd = card.isDualCurrency && _payCurrency == 'USD';
    final cutoffBal = isUsd ? payable.cutoffUsd : payable.cutoffGtq;
    final todayBal = isUsd ? payable.todayUsd : payable.todayGtq;

    if (_paymentOption == 'cutoff') {
      final val = cutoffBal > 0 ? cutoffBal : todayBal;
      if (cutoffBal <= 0 && todayBal > 0) {
        _paymentOption = 'today';
      }
      _amountCtrl.text = val > 0 ? val.toStringAsFixed(2) : '';
    } else if (_paymentOption == 'today') {
      _amountCtrl.text = todayBal > 0 ? todayBal.toStringAsFixed(2) : '';
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        _syncSelections();
        final store = widget.store;
        final primaryCurrency = store.settings.primaryCurrency;
        final rate = store.settings.usdToGtqRate;

        final creditCards = store.accounts
            .where((a) => a.type == AccountType.credit)
            .toList(growable: false);
        final debitAccounts = store.accounts
            .where((a) => a.type != AccountType.credit)
            .toList(growable: false);
        final selectedCard = store.getAccountById(_selectedCardId);

        return Scaffold(
          appBar: AppBar(title: const Text('Pago de Tarjetas')),
          body: creditCards.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.credit_card_outlined,
                          size: 46,
                          color: context.palette.accent,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Sin tarjetas de crédito',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Agrega una tarjeta de crédito en Cuentas para gestionar sus pagos al corte o al día.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: context.palette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 36),
                  children: [
                    if (creditCards.length > 1) ...[
                      const Text(
                        'Selecciona la tarjeta a pagar',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: creditCards.map((card) {
                          final sel = card.id == selectedCard?.id;
                          return ChoiceChip(
                            label: Text('${card.emoji} ${card.name}'),
                            selected: sel,
                            selectedColor: Color(card.colorValue),
                            labelStyle: TextStyle(
                              fontSize: 12,
                              color: sel ? Colors.white : null,
                              fontWeight: FontWeight.w600,
                            ),
                            onSelected: (_) {
                              setState(() {
                                _selectedCardId = card.id;
                                if (!card.isDualCurrency) {
                                  _payCurrency = primaryCurrency;
                                }
                                _paymentOption = 'cutoff';
                                _applyPresetAmount(card);
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                    ],

                    if (selectedCard != null) ...[
                      _buildCardSummary(
                        context,
                        selectedCard,
                        primaryCurrency,
                      ),
                      const SizedBox(height: 12),
                      if (selectedCard.hasCashback) ...[
                        _buildCashbackCard(
                          context,
                          selectedCard,
                          primaryCurrency,
                        ),
                        const SizedBox(height: 12),
                      ],
                      _buildPaymentSection(
                        context,
                        selectedCard,
                        debitAccounts,
                        primaryCurrency,
                        rate,
                      ),
                    ],
                  ],
                ),
        );
      },
    );
  }

  Widget _buildCardSummary(
    BuildContext context,
    AccountModel card,
    String primaryCurrency,
  ) {
    final payable = widget.store.getCardPayableBalances(card);
    final lastCutoffDate = widget.store.getLastCutoffDate(card);
    final isDual = card.isDualCurrency;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Color(card.colorValue),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(card.emoji, style: const TextStyle(fontSize: 18)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        card.name,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Corte día ${card.cutoffDay} (Último: ${CurrencyFormatter.formatShortDate(lastCutoffDate)})',
                        style: TextStyle(
                          fontSize: 11,
                          color: context.palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: card.isPaidThisCycle
                        ? context.palette.incomeSoftBg
                        : context.palette.expenseSoftBg,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    card.isPaidThisCycle ? '✓ Pagada' : 'Pendiente',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: card.isPaidThisCycle
                          ? context.palette.income
                          : context.palette.expense,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            if (isDual) ...[
              Row(
                children: [
                  Expanded(
                    child: _currencyBalanceBox(
                      context,
                      title: 'Quetzales (Q)',
                      cutoffVal: CurrencyFormatter.format(
                        payable.cutoffGtq,
                        currency: 'GTQ',
                      ),
                      todayVal: CurrencyFormatter.format(
                        payable.todayGtq,
                        currency: 'GTQ',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _currencyBalanceBox(
                      context,
                      title: 'Dólares (\$)',
                      cutoffVal: CurrencyFormatter.format(
                        payable.cutoffUsd,
                        currency: 'USD',
                      ),
                      todayVal: CurrencyFormatter.format(
                        payable.todayUsd,
                        currency: 'USD',
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: _statItem(
                      context,
                      'Saldo al corte',
                      CurrencyFormatter.format(
                        payable.cutoffGtq,
                        currency: primaryCurrency,
                      ),
                      context.palette.warning,
                    ),
                  ),
                  Expanded(
                    child: _statItem(
                      context,
                      'Saldo al día',
                      CurrencyFormatter.format(
                        payable.todayGtq,
                        currency: primaryCurrency,
                      ),
                      context.palette.expense,
                    ),
                  ),
                  Expanded(
                    child: _statItem(
                      context,
                      'Disponible',
                      CurrencyFormatter.format(
                        card.availableCredit,
                        currency: primaryCurrency,
                      ),
                      context.palette.income,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _currencyBalanceBox(
    BuildContext context, {
    required String title,
    required String cutoffVal,
    required String todayVal,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            'Al corte: $cutoffVal',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: context.palette.warning,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Al día: $todayVal',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: context.palette.expense,
            ),
          ),
        ],
      ),
    );
  }

  Widget _statItem(
    BuildContext context,
    String label,
    String value,
    Color color,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 10.5, color: context.palette.textMuted),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCashbackCard(
    BuildContext context,
    AccountModel card,
    String primaryCurrency,
  ) {
    final cbGtq = card.cashbackGtq;
    final cbUsd = card.isDualCurrency ? card.accumulatedCashbackUsd : 0.0;
    final hasAnyCb = cbGtq > 0.005 || cbUsd > 0.005;
    final String cbText;
    if (card.isDualCurrency && cbUsd > 0.005) {
      cbText = cbGtq > 0.005
          ? '${CurrencyFormatter.format(cbGtq, currency: primaryCurrency)} + ${CurrencyFormatter.format(cbUsd, currency: 'USD')}'
          : CurrencyFormatter.format(cbUsd, currency: 'USD');
    } else {
      cbText = CurrencyFormatter.format(cbGtq, currency: primaryCurrency);
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: context.palette.incomeSoftBg,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(
                Icons.redeem_rounded,
                color: context.palette.income,
                size: 18,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Cashback acumulado',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    cbText,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: context.palette.income,
                    ),
                  ),
                  Text(
                    hasAnyCb
                        ? 'Se descuenta automáticamente del saldo a pagar'
                        : 'Sin cashback pendiente por descontar',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: context.palette.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPaymentSection(
    BuildContext context,
    AccountModel card,
    List<AccountModel> debitAccounts,
    String primaryCurrency,
    double rate,
  ) {
    final payable = widget.store.getCardPayableBalances(card);
    final isUsdPay = card.isDualCurrency && _payCurrency == 'USD';
    final cutoffAmount = isUsdPay ? payable.cutoffUsd : payable.cutoffGtq;
    final todayAmount = isUsdPay ? payable.todayUsd : payable.todayGtq;
    final rawCutoffAmount = isUsdPay
        ? payable.rawCutoffUsd
        : payable.rawCutoffGtq;
    final currencyCashback = isUsdPay
        ? card.accumulatedCashbackUsd
        : card.cashbackGtq;
    final payCurrencyLabel = isUsdPay ? 'USD' : primaryCurrency;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Realizar pago',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
            ),
            if (card.isDualCurrency) ...[
              const SizedBox(height: 10),
              const Text(
                'Moneda a pagar (por separado):',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: 'GTQ',
                      label: Text('Quetzales (Q)'),
                    ),
                    ButtonSegment(
                      value: 'USD',
                      label: Text('Dólares (\$)'),
                    ),
                  ],
                  selected: {_payCurrency},
                  onSelectionChanged: (s) {
                    setState(() {
                      _payCurrency = s.first;
                      _applyPresetAmount(card);
                    });
                  },
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'Opción de pago:',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: Text(
                    'Pagar saldo al corte (${CurrencyFormatter.format(cutoffAmount, currency: payCurrencyLabel)})',
                  ),
                  selected: _paymentOption == 'cutoff',
                  selectedColor: context.palette.accentFill,
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: _paymentOption == 'cutoff' ? Colors.white : null,
                  ),
                  onSelected: (_) {
                    setState(() {
                      _paymentOption = 'cutoff';
                      _amountCtrl.text = cutoffAmount > 0
                          ? cutoffAmount.toStringAsFixed(2)
                          : '';
                    });
                  },
                ),
                ChoiceChip(
                  label: Text(
                    'Pagar saldo al día (${CurrencyFormatter.format(todayAmount, currency: payCurrencyLabel)})',
                  ),
                  selected: _paymentOption == 'today',
                  selectedColor: context.palette.accentFill,
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: _paymentOption == 'today' ? Colors.white : null,
                  ),
                  onSelected: (_) {
                    setState(() {
                      _paymentOption = 'today';
                      _amountCtrl.text = todayAmount > 0
                          ? todayAmount.toStringAsFixed(2)
                          : '';
                    });
                  },
                ),
                ChoiceChip(
                  label: const Text('Pagar saldo personalizado'),
                  selected: _paymentOption == 'custom',
                  selectedColor: context.palette.accentFill,
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: _paymentOption == 'custom' ? Colors.white : null,
                  ),
                  onSelected: (_) {
                    setState(() {
                      _paymentOption = 'custom';
                      _amountCtrl.clear();
                    });
                    _amountFocusNode.requestFocus();
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _amountCtrl,
              focusNode: _amountFocusNode,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              decoration: InputDecoration(
                labelText: 'Monto a pagar ($payCurrencyLabel)',
                prefixText: isUsdPay ? '\$ ' : 'Q ',
              ),
              onChanged: (_) {
                if (_paymentOption != 'custom') {
                  setState(() => _paymentOption = 'custom');
                }
              },
            ),
            if (currencyCashback > 0.005 &&
                (rawCutoffAmount > 0.005 || todayAmount > 0.005))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Cashback ${CurrencyFormatter.format(currencyCashback, currency: payCurrencyLabel)} ya descontado del saldo a pagar.',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: context.palette.income,
                  ),
                ),
              ),
            if (isUsdPay)
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _amountCtrl,
                builder: (context, val, _) {
                  final usd = double.tryParse(val.text.trim()) ?? 0.0;
                  if (usd <= 0) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Se debitarán ${CurrencyFormatter.format(usd * rate, currency: primaryCurrency)} de tu cuenta (TC Q${rate.toStringAsFixed(2)})',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: context.palette.accent,
                      ),
                    ),
                  );
                },
              ),
            const SizedBox(height: 14),
            const Text(
              'Cuenta a debitar (Débito o Ahorro) *',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            if (debitAccounts.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: context.palette.warningSoftBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Necesitas al menos una cuenta de débito o ahorro para pagar la tarjeta.',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: context.palette.warning,
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => AccountsManagementModal.showAccountForm(
                        context,
                        widget.store,
                      ),
                      icon: const Icon(Icons.add, size: 15),
                      label: const Text('Crear cuenta'),
                    ),
                  ],
                ),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: debitAccounts.map((acc) {
                  final sel = acc.id == _selectedDebitAccountId;
                  return ChoiceChip(
                    label: Text(
                      '${acc.emoji} ${acc.name} (${CurrencyFormatter.format(acc.currentBalance, currency: primaryCurrency)})',
                    ),
                    selected: sel,
                    selectedColor: Color(acc.colorValue),
                    labelStyle: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: sel ? Colors.white : null,
                    ),
                    onSelected: (_) =>
                        setState(() => _selectedDebitAccountId = acc.id),
                  );
                }).toList(),
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: context.palette.accentFill,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                onPressed: debitAccounts.isEmpty
                    ? null
                    : () => _submitPayment(card),
                icon: const Icon(Icons.payments_outlined, size: 18),
                label: const Text(
                  'Confirmar pago de tarjeta',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _submitPayment(AccountModel card) async {
    final amount = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    final payable = widget.store.getCardPayableBalances(card);
    final isUsdPay = card.isDualCurrency && _payCurrency == 'USD';
    final rawCutoff = isUsdPay ? payable.rawCutoffUsd : payable.rawCutoffGtq;
    final currencyCb = isUsdPay
        ? card.accumulatedCashbackUsd
        : card.cashbackGtq;
    final cashbackCoversCutoff =
        _paymentOption == 'cutoff' &&
        amount <= 0 &&
        rawCutoff > 0.005 &&
        currencyCb > 0.005;

    if ((amount <= 0 && !cashbackCoversCutoff) ||
        _selectedDebitAccountId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ingresa un monto mayor a 0 y selecciona una cuenta.'),
        ),
      );
      return;
    }

    final ok = await widget.store.payCreditCardFromAccount(
      creditAccountId: card.id,
      sourceAccountId: _selectedDebitAccountId!,
      amountInPayCurrency: amount,
      payCurrency: _payCurrency,
      markCutoffPaid: _paymentOption == 'cutoff' || _paymentOption == 'today',
    );

    if (!mounted) return;
    if (ok) {
      final updated = widget.store.getAccountById(card.id);
      if (updated != null) {
        setState(() {
          if (_paymentOption == 'custom') {
            _amountCtrl.clear();
          } else {
            _applyPresetAmount(updated);
          }
        });
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cashbackCoversCutoff
                ? 'Corte cubierto automáticamente con cashback en ${card.name}.'
                : 'Pago de ${CurrencyFormatter.format(amount, currency: _payCurrency)} aplicado a ${card.name} (con descuento de cashback).',
          ),
        ),
      );
    }
  }
}
