import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/finance_store.dart';
import '../theme/app_theme.dart';

class PeriodSelectorBar extends StatelessWidget {
  final FinanceStore store;
  const PeriodSelectorBar({super.key, required this.store});

  static const List<String> _esMonths = [
    'Ene',
    'Feb',
    'Mar',
    'Abr',
    'May',
    'Jun',
    'Jul',
    'Ago',
    'Sep',
    'Oct',
    'Nov',
    'Dic',
  ];

  String _formatEsShort(DateTime d) {
    return '${d.day.toString().padLeft(2, '0')} ${_esMonths[d.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final range = store.activeDateRange;
    final mode = store.settings.periodMode;
    final isCustom = mode == 'custom_range';

    String modeLabel;
    if (mode == 'cutoff_cycle') {
      modeLabel = 'Corte día ${store.settings.financialCutoffDay}';
    } else if (mode == 'custom_range') {
      modeLabel = 'Rango';
    } else {
      modeLabel = 'Mes';
    }

    final rangeLabel = range.start.year == range.end.year
        ? '${_formatEsShort(range.start)} - ${_formatEsShort(range.end)} ${range.end.year}'
        : '${_formatEsShort(range.start)} ${range.start.year} - ${_formatEsShort(range.end)} ${range.end.year}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Theme.of(context).dividerTheme.color ?? const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        children: [
          if (!isCustom)
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              tooltip: 'Período anterior',
              onPressed: () => store.shiftPeriod(-1),
              icon: const Icon(Icons.chevron_left_rounded, size: 20),
            )
          else
            const SizedBox(width: 4),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _showPeriodConfigSheet(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.date_range_rounded,
                      size: 15,
                      color: context.palette.accent,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '$modeLabel • $rangeLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.expand_more_rounded,
                      size: 16,
                      color: context.palette.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (!isCustom)
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              tooltip: 'Siguiente período',
              onPressed: () => store.shiftPeriod(1),
              icon: const Icon(Icons.chevron_right_rounded, size: 20),
            )
          else
            const SizedBox(width: 4),
        ],
      ),
    );
  }

  void _showPeriodConfigSheet(BuildContext context) {
    final settings = store.settings;
    String selectedMode = settings.periodMode;
    int selectedCutoffDay = settings.financialCutoffDay;
    DateTimeRange? customRange =
        (settings.customPeriodStart != null && settings.customPeriodEnd != null)
        ? DateTimeRange(
            start: settings.customPeriodStart!,
            end: settings.customPeriodEnd!,
          )
        : store.activeDateRange;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final previewFmt = DateFormat('dd/MM/yyyy');
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Período y rango de fechas',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (store.periodOffset != 0)
                        TextButton(
                          onPressed: () {
                            store.resetPeriodOffset();
                            Navigator.pop(ctx);
                          },
                          child: const Text('Hoy'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Define cómo se calculan tu mes financiero, límites mensuales y movimientos recurrentes.',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.palette.textMuted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: 'calendar_month',
                          label: Text('Mes'),
                        ),
                        ButtonSegment(
                          value: 'cutoff_cycle',
                          label: Text('Por corte'),
                        ),
                        ButtonSegment(
                          value: 'custom_range',
                          label: Text('Rango'),
                        ),
                      ],
                      selected: {selectedMode},
                      onSelectionChanged: (s) =>
                          setState(() => selectedMode = s.first),
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (selectedMode == 'calendar_month')
                    Text(
                      'Del día 1 al último día de cada mes calendario.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.palette.textMuted,
                      ),
                    )
                  else if (selectedMode == 'cutoff_cycle') ...[
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Día de corte mensual:',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          'Día $selectedCutoffDay',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: context.palette.accent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 130,
                      child: SingleChildScrollView(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: List.generate(31, (i) {
                            final day = i + 1;
                            final sel = day == selectedCutoffDay;
                            return ChoiceChip(
                              label: Text('$day'),
                              selected: sel,
                              selectedColor: context.palette.accentFill,
                              labelStyle: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: sel ? Colors.white : null,
                              ),
                              onSelected: (_) =>
                                  setState(() => selectedCutoffDay = day),
                            );
                          }),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Tu mes financiero irá del día $selectedCutoffDay al día ${selectedCutoffDay == 1 ? 'fin de mes' : '${selectedCutoffDay - 1} del mes siguiente'}.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.palette.textMuted,
                      ),
                    ),
                  ] else ...[
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                      ),
                      onPressed: () async {
                        final picked = await showDateRangePicker(
                          context: ctx,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2035),
                          initialDateRange: customRange,
                        );
                        if (picked != null) {
                          setState(() => customRange = picked);
                        }
                      },
                      icon: const Icon(Icons.calendar_month_outlined, size: 18),
                      label: Text(
                        customRange != null
                            ? '${previewFmt.format(customRange!.start)}  →  ${previewFmt.format(customRange!.end)}'
                            : 'Seleccionar rango de fechas',
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: context.palette.accentFill,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () {
                        store.updatePeriodConfig(
                          mode: selectedMode,
                          financialCutoffDay: selectedCutoffDay,
                          customStart: customRange?.start,
                          customEnd: customRange?.end,
                        );
                        Navigator.pop(ctx);
                      },
                      child: const Text(
                        'Aplicar período',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
