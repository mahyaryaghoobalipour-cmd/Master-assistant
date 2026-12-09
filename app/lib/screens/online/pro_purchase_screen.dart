import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../../logic/plan_catalog.dart';
import '../../logic/plan_service.dart';
import '../../widgets/app_background.dart';
import '../../widgets/tr_text.dart';

/// One page: terms first, then (after the box is ticked) the price table.
class ProPurchaseScreen extends StatefulWidget {
  const ProPurchaseScreen({super.key});

  @override
  State<ProPurchaseScreen> createState() => _ProPurchaseScreenState();
}

class _ProPurchaseScreenState extends State<ProPurchaseScreen> {
  bool _accepted = false;
  bool _savingTerms = false;
  bool _yearly = false;
  bool _busy = false;
  int _h = 4;
  int _p = 10;
  int _q = 360;
  String? _msg;
  PlanAvailability? _avail;
  Map<String, ProductDetails> _products = {};

  @override
  void initState() {
    super.initState();
    PlanService.start((m) {
      if (mounted) setState(() => _msg = m);
    });
  }

  @override
  void dispose() {
    PlanService.stop();
    super.dispose();
  }

  Future<void> _onAccept(bool v) async {
    if (!v) {
      setState(() {
        _accepted = false;
        _msg = null;
      });
      return;
    }
    setState(() {
      _savingTerms = true;
      _msg = null;
    });
    try {
      await PlanService.acceptTerms();
      if (!mounted) return;
      setState(() {
        _accepted = true;
        _savingTerms = false;
      });
      _loadStore();
    } catch (_) {
      if (mounted) {
        setState(() {
          _savingTerms = false;
          _msg = 'Could not save your acceptance. Check your connection and try again.';
        });
      }
    }
  }

  Future<void> _loadStore() async {
    try {
      final p = await PlanService.loadProducts();
      if (mounted) setState(() => _products = p);
    } catch (_) {}
    try {
      final a = await PlanService.availability();
      if (mounted) setState(() => _avail = a);
    } catch (_) {}
  }

  String get _plan => _yearly ? 'yearly' : 'monthly';
  ProductDetails? get _pd => _products['${PlanCatalog.productId(_h, _p, _q)}|$_plan'];
  bool get _covered => _avail != null && _avail!.allows(_q, _h, _p, _yearly);

  Future<void> _buy() async {
    final pd = _pd;
    if (pd == null) {
      setState(() => _msg = 'This plan is not available in the store yet.');
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      await PlanService.buy(pd);
    } catch (_) {
      if (mounted) setState(() => _msg = 'Could not start the purchase.');
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _myPlans() {
    return StreamBuilder<List<MyPlan>>(
      stream: PlanService.myPlans(),
      builder: (context, snap) {
        final plans = (snap.data ?? []).where((p) => !p.isTrial).toList();
        if (plans.isEmpty) return const SizedBox.shrink();
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.08),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const TrText('My plans', style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              for (final p in plans) Text(p.label, style: const TextStyle(color: Colors.white70)),
            ],
          ),
        );
      },
    );
  }

  Widget _termsCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 240,
            child: Scrollbar(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < PlanCatalog.terms.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: TrText(
                          PlanCatalog.terms[i],
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: (i == 0 || i == 4) ? FontWeight.bold : FontWeight.normal,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const Divider(color: Colors.white24),
          Row(
            children: [
              Checkbox(
                value: _accepted,
                onChanged: _savingTerms ? null : (v) => _onAccept(v ?? false),
              ),
              const Expanded(
                child: TrText(
                  'I have read the refund policy and purchase rules above and I accept them.',
                  style: TextStyle(color: Colors.white),
                ),
              ),
              if (_savingTerms) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _table() {
    final combos = <List<int>>[
      for (final h in PlanCatalog.hoursOptions)
        for (final p in PlanCatalog.peopleOptions) [h, p],
    ];
    Widget cell(Widget child, {bool sel = false, VoidCallback? onTap}) => InkWell(
          onTap: onTap,
          child: Container(
            height: 46,
            alignment: Alignment.center,
            color: sel ? Colors.amber.withOpacity(0.28) : Colors.transparent,
            child: child,
          ),
        );
    const hs = TextStyle(color: Colors.white70, fontSize: 11);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const FixedColumnWidth(70),
        columnWidths: const {0: FixedColumnWidth(58)},
        border: TableBorder.all(color: Colors.white24),
        children: [
          TableRow(children: [
            cell(const Text('Quality', style: hs)),
            for (final c in combos)
              cell(Text('${c[0]} h\n${c[1]} people', textAlign: TextAlign.center, style: hs)),
          ]),
          for (final q in PlanCatalog.qualities)
            TableRow(children: [
              cell(Text('${q}p', style: const TextStyle(color: Colors.white))),
              for (final c in combos)
                cell(
                  Text(
                    '\$${_yearly ? PlanCatalog.yearlyPrice(q, c[0], c[1]) : PlanCatalog.monthlyPrice(q, c[0], c[1])}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                  sel: _q == q && _h == c[0] && _p == c[1],
                  onTap: () => setState(() {
                    _q = q;
                    _h = c[0];
                    _p = c[1];
                  }),
                ),
            ]),
        ],
      ),
    );
  }

  List<Widget> _pricing() {
    final usd = _yearly
        ? PlanCatalog.yearlyPrice(_q, _h, _p)
        : PlanCatalog.monthlyPrice(_q, _h, _p);
    final price = _pd?.price ?? '\$$usd';
    const w = TextStyle(color: Colors.white);
    return [
      const SizedBox(height: 16),
      Row(
        children: [
          ChoiceChip(
            label: const Text('Monthly'),
            selected: !_yearly,
            onSelected: (_) => setState(() => _yearly = false),
          ),
          const SizedBox(width: 8),
          ChoiceChip(
            label: const Text('Yearly (2 months free)'),
            selected: _yearly,
            onSelected: (_) => setState(() => _yearly = true),
          ),
        ],
      ),
      const SizedBox(height: 10),
      _table(),
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$price / ${_yearly ? 'year' : 'month'}',
                style: const TextStyle(color: Colors.amberAccent, fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text('$_h hours per month (about ${PlanCatalog.perWeek(_h)} per week, max ${PlanCatalog.maxHoursPerDay(_h)} h per day)', style: w),
            Text('Up to $_p people (teacher not counted)', style: w),
            Text('Video quality: adaptive, up to ${_q}p', style: w),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (_avail != null && !_covered)
        const TrText('This package is temporarily unavailable. Please try again later.',
            style: TextStyle(color: Colors.orangeAccent)),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: (_busy || !_covered) ? null : _buy,
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(_avail == null ? 'Checking availability…' : 'Buy'),
        ),
      ),
      TextButton(
        onPressed: () => PlanService.restore(),
        child: const TrText('Restore purchases'),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Colors.white,
          title: const TrText('Lernova Pro'),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _myPlans(),
              _termsCard(),
              if (_accepted) ..._pricing(),
              if (_msg != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_msg!, style: const TextStyle(color: Colors.orangeAccent)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
