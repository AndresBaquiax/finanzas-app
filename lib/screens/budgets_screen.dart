import 'package:flutter/material.dart';
import '../models/account_model.dart';
import '../models/budget_limit_model.dart';
import '../models/category_model.dart';
import '../services/finance_store.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/period_selector_bar.dart';
import 'settings_screen.dart';

class BudgetsScreen extends StatefulWidget {
  final FinanceStore store;
  const BudgetsScreen({super.key, required this.store});

  @override
  State<BudgetsScreen> createState() => _BudgetsScreenState();
}

class _BudgetsScreenState extends State<BudgetsScreen> {
  String _filterScope = 'all'; // 'all', 'category', 'card'

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final currency = store.settings.primaryCurrency;
    final allBudgets = store.budgets;

    final filteredBudgets = allBudgets.where((b) {
      if (_filterScope == 'card') {
        return b.accountId != null && b.accountId!.isNotEmpty;
      }
      if (_filterScope == 'category') {
        return b.accountId == null || b.accountId!.isEmpty;
      }
      return true;
    }).toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        leading: SettingsScreen.buildHeaderButton(context, store),
        titleSpacing: 0,
        title: const Text('Límites Mensuales'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: context.palette.accentFill,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: () => _showBudgetForm(context),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Nuevo'),
            ),
          ),
        ],
      ),
      body: allBudgets.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: context.palette.accent.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        Icons.track_changes_rounded,
                        size: 26,
                        color: context.palette.accent,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Sin límites configurados',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Define un presupuesto mensual por categoría/subcategoría o por tarjeta/cuenta para controlar cuánto llevas gastado.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(
                          context,
                        ).colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: context.palette.accentFill,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          onPressed: () =>
                              _showBudgetForm(context, initialByCard: false),
                          icon: const Icon(Icons.category_outlined, size: 16),
                          label: const Text('Límite por Categoría'),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          onPressed: () =>
                              _showBudgetForm(context, initialByCard: true),
                          icon: const Icon(
                            Icons.credit_card_outlined,
                            size: 16,
                          ),
                          label: const Text('Límite por Tarjeta'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 88),
              children: [
                PeriodSelectorBar(store: store),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: 'all',
                        label: Text('Todos (${allBudgets.length})'),
                      ),
                      const ButtonSegment(
                        value: 'category',
                        label: Text('Categorías'),
                      ),
                      const ButtonSegment(
                        value: 'card',
                        label: Text('Tarjetas'),
                      ),
                    ],
                    selected: {_filterScope},
                    onSelectionChanged: (s) =>
                        setState(() => _filterScope = s.first),
                  ),
                ),
                const SizedBox(height: 10),
                if (filteredBudgets.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          'No hay límites en este filtro.',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.palette.textMuted,
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  for (final budget in filteredBudgets)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: RepaintBoundary(
                        child: _buildBudgetCard(context, budget, currency),
                      ),
                    ),
              ],
            ),
    );
  }

  Widget _buildBudgetCard(
    BuildContext context,
    BudgetLimitModel budget,
    String currency,
  ) {
    final store = widget.store;
    final cat = store.getCategoryById(budget.categoryId);
    final acc = store.getAccountById(budget.accountId);
    final isCardCutoffScoped =
        acc != null &&
        acc.type == AccountType.credit &&
        store.settings.periodMode != 'custom_range';
    final effectiveRange = isCardCutoffScoped
        ? store.computeCutoffCycleRange(
            acc.cutoffDay,
            offset: store.periodOffset,
          )
        : store.activeDateRange;
    final spent = store.calculateBudgetSpent(
      budget,
      range: effectiveRange,
    );
    final limit = budget.monthlyLimit;
    final exceeded = spent > limit;
    final remaining = limit - spent;
    final ratio = limit > 0 ? (spent / limit).clamp(0.0, 1.0) : 0.0;

    final palette = context.palette;
    final statusColor = exceeded
        ? palette.expense
        : ratio >= 0.85
        ? palette.warning
        : palette.income;

    final statusBg = exceeded
        ? palette.expenseSoftBg
        : ratio >= 0.85
        ? palette.warningSoftBg
        : palette.incomeSoftBg;

    String scopeSubtitle;
    if (acc != null && cat != null) {
      scopeSubtitle =
          '${acc.emoji} ${acc.name} • ${cat.name}${budget.subcategory != null ? ' (${budget.subcategory})' : ''}';
    } else if (acc != null) {
      scopeSubtitle = 'Tarjeta/Cuenta: ${acc.emoji} ${acc.name}';
    } else if (cat != null) {
      scopeSubtitle =
          '${cat.name}${budget.subcategory != null ? ' • ${budget.subcategory}' : ' • Todas las cuentas'}';
    } else {
      scopeSubtitle = 'Todos los gastos generales';
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showBudgetBreakdownSheet(
          context,
          budget,
          effectiveRange,
          spent,
          currency,
        ),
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
                      color: Color(budget.colorValue).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      budget.emoji,
                      style: const TextStyle(fontSize: 18),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          budget.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                        Text(
                          scopeSubtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurface.withValues(alpha: 0.55),
                          ),
                        ),
                        if (isCardCutoffScoped)
                          Text(
                            'Corte: ${CurrencyFormatter.formatShortDate(effectiveRange.start)} - ${CurrencyFormatter.formatShortDate(effectiveRange.end)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: palette.accent,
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
                    color: statusBg,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    exceeded ? 'Excedido' : 'En rango',
                    style: TextStyle(
                      color: statusColor,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => _showBudgetForm(context, existing: budget),
                  child: const Padding(
                    padding: EdgeInsets.all(5),
                    child: Icon(Icons.edit_outlined, size: 17),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => store.deleteBudgetLimit(budget.id),
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: Icon(
                      Icons.delete_outline,
                      size: 17,
                      color: palette.expense,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 6,
                backgroundColor: palette.track,
                color: statusColor,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _metricCol(
                    context,
                    'Gastado',
                    CurrencyFormatter.format(spent, currency: currency),
                    statusColor,
                  ),
                ),
                Expanded(
                  child: _metricCol(
                    context,
                    'Límite',
                    CurrencyFormatter.format(limit, currency: currency),
                    null,
                  ),
                ),
                Expanded(
                  child: _metricCol(
                    context,
                    exceeded ? 'Exceso' : 'Restante',
                    CurrencyFormatter.format(
                      remaining.abs(),
                      currency: currency,
                    ),
                    exceeded ? palette.expense : palette.income,
                  ),
                ),
              ],
            ),
          ],
        ),
        ),
      ),
    );
  }

  void _showBudgetBreakdownSheet(
    BuildContext context,
    BudgetLimitModel budget,
    DateTimeRange effectiveRange,
    double totalSpent,
    String currency,
  ) {
    final store = widget.store;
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

    final items = <({
      String title,
      String subtitle,
      double countedAmount,
    })>[];

    for (final tx in store.transactions) {
      if (tx.type.name != 'expense') continue;
      if (tx.categoryId == 'cat_loan') continue;
      if (filterAcc != null && tx.accountId != filterAcc) continue;
      if (filterCat != null && tx.categoryId != filterCat) continue;
      if (filterSub != null && tx.subcategory.toLowerCase() != filterSub) {
        continue;
      }
      final counted = store.effectiveExpenseAmountInRange(
        tx,
        range: effectiveRange,
      );
      if (counted <= 0) continue;
      final label = tx.note.isNotEmpty
          ? tx.note
          : (tx.subcategory.isNotEmpty
                ? '${tx.categoryName} • ${tx.subcategory}'
                : tx.categoryName);
      final indices = tx.isInstallment
          ? store.installmentIndicesInRange(tx, effectiveRange)
          : const <int>[];
      final instText = indices.isNotEmpty
          ? ' • Cuota ${indices.first}/${tx.installmentsTotal}'
          : '';
      items.add((
        title: label,
        subtitle:
            '${CurrencyFormatter.formatShortDate(tx.date)} • ${tx.categoryName}$instText',
        countedAmount: counted,
      ));
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                budget.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Período: ${CurrencyFormatter.formatShortDate(effectiveRange.start)} - ${CurrencyFormatter.formatShortDate(effectiveRange.end)} • Total: ${CurrencyFormatter.format(totalSpent, currency: currency)}',
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.palette.textMuted,
                ),
              ),
              const SizedBox(height: 12),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: Text(
                      'No hay gastos en este período.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.palette.textMuted,
                      ),
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.5,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final item = items[i];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          item.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: context.palette.textMuted,
                          ),
                        ),
                        trailing: Text(
                          CurrencyFormatter.format(
                            item.countedAmount,
                            currency: currency,
                          ),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: context.palette.expense,
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metricCol(
    BuildContext context,
    String label,
    String value,
    Color? color,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            color: context.palette.textMuted,
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ],
    );
  }

  void _showBudgetForm(
    BuildContext context, {
    BudgetLimitModel? existing,
    bool initialByCard = false,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _BudgetFormPage(
          store: widget.store,
          existing: existing,
          initialByCard: initialByCard,
        ),
      ),
    );
  }
}

class _BudgetFormPage extends StatefulWidget {
  final FinanceStore store;
  final BudgetLimitModel? existing;
  final bool initialByCard;

  const _BudgetFormPage({
    required this.store,
    this.existing,
    this.initialByCard = false,
  });

  @override
  State<_BudgetFormPage> createState() => _BudgetFormPageState();
}

class _BudgetFormPageState extends State<_BudgetFormPage> {
  late TextEditingController _nameCtrl;
  late TextEditingController _limitCtrl;
  late bool _byCardMode;
  String? _selectedAccountId;
  String? _selectedCatId;
  String? _selectedSub;
  late int _selectedColor;
  late String _selectedEmoji;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _byCardMode = e != null
        ? (e.accountId != null && e.accountId!.isNotEmpty)
        : widget.initialByCard;

    _selectedAccountId = e?.accountId;
    if (_byCardMode &&
        _selectedAccountId == null &&
        widget.store.accounts.isNotEmpty) {
      final creditCard = widget.store.accounts.firstWhere(
        (a) => a.type == AccountType.credit,
        orElse: () => widget.store.accounts.first,
      );
      _selectedAccountId = creditCard.id;
    }

    final initialAcc = widget.store.getAccountById(_selectedAccountId);

    _nameCtrl = TextEditingController(
      text:
          e?.name ??
          (_byCardMode && initialAcc != null
              ? 'Límite ${initialAcc.name}'
              : ''),
    );
    _limitCtrl = TextEditingController(
      text: e != null ? e.monthlyLimit.toStringAsFixed(2) : '',
    );
    _selectedCatId = e?.categoryId;
    _selectedSub = e?.subcategory;
    _selectedColor =
        e?.colorValue ??
        initialAcc?.colorValue ??
        AppTheme.accountSolidColors[1];
    _selectedEmoji =
        e?.emoji ?? initialAcc?.emoji ?? (_byCardMode ? '💳' : '🎯');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _limitCtrl.dispose();
    super.dispose();
  }

  void _onModeChanged(bool byCard) {
    setState(() {
      _byCardMode = byCard;
      if (byCard) {
        if (_selectedAccountId == null && widget.store.accounts.isNotEmpty) {
          final creditCard = widget.store.accounts.firstWhere(
            (a) => a.type == AccountType.credit,
            orElse: () => widget.store.accounts.first,
          );
          _selectedAccountId = creditCard.id;
          _selectedColor = creditCard.colorValue;
          _selectedEmoji = creditCard.emoji;
          if (_nameCtrl.text.trim().isEmpty) {
            _nameCtrl.text = 'Límite ${creditCard.name}';
          }
        }
      } else {
        _selectedAccountId = null;
        if (_nameCtrl.text.startsWith('Límite ')) {
          _nameCtrl.text = '';
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    CategoryModel? currentCat;
    if (_selectedCatId != null) {
      currentCat = widget.store.getCategoryById(_selectedCatId);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.existing == null ? 'Nuevo Límite' : 'Editar Límite',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
        children: [
          // 1. Mode Selector: Por Categoría vs Por Tarjeta / Cuenta
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: false,
                  label: Text('Por Categoría'),
                ),
                ButtonSegment(
                  value: true,
                  label: Text('Por Tarjeta / Cuenta'),
                ),
              ],
              selected: {_byCardMode},
              onSelectionChanged: (s) => _onModeChanged(s.first),
            ),
          ),
          const SizedBox(height: 12),

          // 2. Name & Monthly Limit Amount
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  TextField(
                    controller: _nameCtrl,
                    style: const TextStyle(fontSize: 13.5),
                    decoration: InputDecoration(
                      labelText: 'Nombre del límite *',
                      hintText: _byCardMode
                          ? 'Ej. Límite Visa Dúo, Tope Tarjeta Gasolina...'
                          : 'Ej. Salidas del mes, Restaurantes...',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _limitCtrl,
                    style: const TextStyle(fontSize: 13.5),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText:
                          'Monto máximo mensual (${widget.store.settings.primaryCurrency}) *',
                      hintText: '1000.00',
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 3. Card / Account Selector
          if (widget.store.accounts.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              _byCardMode
                  ? 'Selecciona la tarjeta o cuenta a limitar *'
                  : 'Tarjeta o cuenta (Opcional)',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (!_byCardMode)
                  ChoiceChip(
                    label: const Text('💳 Todas las cuentas'),
                    selected: _selectedAccountId == null,
                    selectedColor: context.palette.accentFill,
                    labelStyle: TextStyle(
                      fontSize: 11.5,
                      color: _selectedAccountId == null ? Colors.white : null,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) {
                      setState(() => _selectedAccountId = null);
                    },
                  ),
                ...widget.store.accounts.map((acc) {
                  final selected = _selectedAccountId == acc.id;
                  final typeBadge = acc.type == AccountType.credit
                      ? ' (T. Crédito)'
                      : '';
                  return ChoiceChip(
                    label: Text('${acc.emoji} ${acc.name}$typeBadge'),
                    selected: selected,
                    selectedColor: Color(acc.colorValue),
                    labelStyle: TextStyle(
                      fontSize: 11.5,
                      color: selected ? Colors.white : null,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) {
                      setState(() {
                        final prevAcc = widget.store.getAccountById(
                          _selectedAccountId,
                        );
                        _selectedAccountId = acc.id;
                        if (_byCardMode) {
                          _selectedColor = acc.colorValue;
                          _selectedEmoji = acc.emoji;
                          final currentText = _nameCtrl.text.trim();
                          if (currentText.isEmpty ||
                              (prevAcc != null &&
                                  currentText == 'Límite ${prevAcc.name}')) {
                            _nameCtrl.text = 'Límite ${acc.name}';
                          }
                        }
                      });
                    },
                  );
                }),
              ],
            ),
          ],

          // 4. Category & Subcategory Selector
          const SizedBox(height: 14),
          Text(
            _byCardMode
                ? 'Categoría en esta tarjeta (Opcional)'
                : 'Categoría a limitar',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: Text(
                  _byCardMode
                      ? '📊 Todos los gastos de la tarjeta'
                      : '📊 Todos los gastos',
                ),
                selected: _selectedCatId == null,
                selectedColor: context.palette.accentFill,
                labelStyle: TextStyle(
                  fontSize: 11.5,
                  color: _selectedCatId == null ? Colors.white : null,
                  fontWeight: FontWeight.w600,
                ),
                onSelected: (_) {
                  setState(() {
                    _selectedCatId = null;
                    _selectedSub = null;
                  });
                },
              ),
              ...widget.store.expenseCategories.map((c) {
                final selected = _selectedCatId == c.id;
                return ChoiceChip(
                  label: Text('${c.emoji} ${c.name}'),
                  selected: selected,
                  selectedColor: Color(c.colorValue),
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    color: selected ? Colors.white : null,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: (_) {
                    setState(() {
                      _selectedCatId = c.id;
                      _selectedSub = null;
                      if (!_byCardMode) {
                        _selectedColor = c.colorValue;
                        _selectedEmoji = c.emoji;
                      }
                    });
                  },
                );
              }),
            ],
          ),
          if (currentCat != null) ...[
            const SizedBox(height: 12),
            const Text(
              'Subcategoría',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: Text('Todo ${currentCat.name}'),
                  selected: _selectedSub == null,
                  selectedColor: Color(currentCat.colorValue),
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    color: _selectedSub == null ? Colors.white : null,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: (_) => setState(() => _selectedSub = null),
                ),
                ...currentCat.subcategories.map((sub) {
                  final selected = _selectedSub == sub;
                  return ChoiceChip(
                    label: Text(sub),
                    selected: selected,
                    selectedColor: Color(currentCat!.colorValue),
                    labelStyle: TextStyle(
                      fontSize: 11.5,
                      color: selected ? Colors.white : null,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => setState(() => _selectedSub = sub),
                  );
                }),
              ],
            ),
          ],

          // 5. Color & Emoji customization
          const SizedBox(height: 14),
          const Text(
            'Color e ícono del límite',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
          ),
          const SizedBox(height: 6),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: AppTheme.accountSolidColors.take(12).map((col) {
                      final sel = _selectedColor == col;
                      return GestureDetector(
                        onTap: () => setState(() => _selectedColor = col),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(col),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: sel
                                  ? Theme.of(context).colorScheme.onSurface
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: sel
                              ? const Icon(
                                  Icons.check,
                                  color: Colors.white,
                                  size: 14,
                                )
                              : null,
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: const [
                      '🎯',
                      '💳',
                      '🍽️',
                      '🍔',
                      '🎬',
                      '⛽',
                      '🛍️',
                      '☕',
                      '🚨',
                      '🏦',
                      '💎',
                      '🏠',
                    ].map((em) {
                      final sel = _selectedEmoji == em;
                      return ChoiceChip(
                        label: Text(em),
                        selected: sel,
                        selectedColor: Color(_selectedColor),
                        onSelected: (_) => setState(() => _selectedEmoji = em),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 18),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.accentFill,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: _save,
            child: const Text(
              'Guardar límite',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }

  void _save() {
    final name = _nameCtrl.text.trim();
    final amount = double.tryParse(_limitCtrl.text.trim()) ?? 0.0;
    if (name.isEmpty || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ingresa un nombre y un monto mayor a 0.'),
        ),
      );
      return;
    }

    if (_byCardMode && _selectedAccountId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selecciona la tarjeta o cuenta para este límite.'),
        ),
      );
      return;
    }

    widget.store.saveBudgetLimit(
      id: widget.existing?.id,
      name: name,
      monthlyLimit: amount,
      accountId: _selectedAccountId,
      categoryId: _selectedCatId,
      subcategory: _selectedSub,
      colorValue: _selectedColor,
      emoji: _selectedEmoji,
    );
    Navigator.pop(context);
  }
}
