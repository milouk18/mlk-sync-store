import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../data/repo.dart';
import 'widgets.dart';

class PosPage extends StatefulWidget {
  const PosPage({super.key});

  @override
  State<PosPage> createState() => _PosPageState();
}

class _PosPageState extends State<PosPage> {
  final search = TextEditingController();
  final searchFocus = FocusNode();
  final cardRef = TextEditingController();
  List<Product> results = [];
  final List<CartLine> cart = [];
  String level = 'retail';
  String method = 'cash';
  bool saving = false;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  Future<void> _search(String q) async {
    final r = await Repo.products(q);
    if (mounted) setState(() => results = r);
  }

  void _add(Product p) {
    setState(() {
      final i = cart.indexWhere((l) => l.product.id == p.id);
      if (i >= 0) {
        cart[i].qty += 1;
      } else {
        cart.add(CartLine(p));
      }
    });
  }

  Future<void> _onSubmit(String code) async {
    if (code.trim().isEmpty) return;
    final p = await Repo.productByBarcode(code);
    if (!mounted) return;
    if (p != null) {
      _add(p);
      search.clear();
      _search('');
    } else if (results.length == 1) {
      _add(results.first);
      search.clear();
      _search('');
    } else {
      toast(context, tr('not_found'));
    }
    searchFocus.requestFocus();
  }

  double get total =>
      cart.fold(0, (a, l) => a + l.qty * l.product.priceFor(level));

  Future<void> _pay() async {
    if (cart.isEmpty) {
      toast(context, tr('empty_cart'));
      return;
    }
    setState(() => saving = true);
    await Repo.saveSale(
      lines: cart,
      method: method,
      level: level,
      cardRef: method == 'card' ? cardRef.text.trim() : null,
    );
    if (!mounted) return;
    setState(() {
      cart.clear();
      cardRef.clear();
      saving = false;
    });
    toast(context, tr('sale_saved'));
    _search(search.text);
  }

  Widget _productsPanel() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: TextField(
            controller: search,
            focusNode: searchFocus,
            autofocus: true,
            decoration: InputDecoration(
                hintText: tr('search'),
                prefixIcon: const Icon(Icons.qr_code_scanner)),
            onChanged: _search,
            onSubmitted: _onSubmit,
          ),
        ),
        Expanded(
          child: results.isEmpty
              ? const EmptyView(icon: Icons.inventory_2_outlined)
              : GridView.builder(
                  padding: const EdgeInsets.all(12),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 190,
                    mainAxisExtent: 104,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: results.length,
                  itemBuilder: (_, i) {
                    final p = results[i];
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _add(p),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(p.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              const Spacer(),
                              Text(money(p.priceFor(level)),
                                  style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                      fontWeight: FontWeight.bold)),
                              Text('${tr('stock')}: ${numText(p.stock)}',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: p.isLow ? Colors.orange : null)),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _cartPanel() {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('cart'),
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'retail', label: Text(tr('retail'))),
                ButtonSegment(value: 'semi', label: Text(tr('semi'))),
                ButtonSegment(value: 'wholesale', label: Text(tr('wholesale'))),
              ],
              selected: {level},
              onSelectionChanged: (s) => setState(() => level = s.first),
            ),
            const Divider(),
            Expanded(
              child: cart.isEmpty
                  ? Center(
                      child: Text(tr('empty_cart'),
                          style: TextStyle(color: cs.outline)))
                  : ListView.builder(
                      itemCount: cart.length,
                      itemBuilder: (_, i) {
                        final l = cart[i];
                        final price = l.product.priceFor(level);
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(l.product.name,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                              '${numText(l.qty)} × ${money(price)} = ${money(l.qty * price)}'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.remove_circle_outline),
                                onPressed: () => setState(() {
                                  l.qty -= 1;
                                  if (l.qty <= 0) cart.removeAt(i);
                                }),
                              ),
                              IconButton(
                                icon: const Icon(Icons.add_circle_outline),
                                onPressed: () => setState(() => l.qty += 1),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            const Divider(),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(
                    value: 'cash',
                    icon: const Icon(Icons.payments_outlined),
                    label: Text(tr('cash'))),
                ButtonSegment(
                    value: 'card',
                    icon: const Icon(Icons.credit_card),
                    label: Text(tr('card'))),
              ],
              selected: {method},
              onSelectionChanged: (s) => setState(() => method = s.first),
            ),
            if (method == 'card') ...[
              const SizedBox(height: 8),
              TextField(
                controller: cardRef,
                decoration: InputDecoration(labelText: tr('card_ref')),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Text(tr('total'),
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold)),
                const Spacer(),
                Text(money(total),
                    style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: cs.primary)),
              ],
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16)),
              onPressed: saving ? null : _pay,
              icon: const Icon(Icons.check_circle),
              label: Text(tr('pay'), style: const TextStyle(fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth >= 760) {
        return Row(
          children: [
            Expanded(flex: 3, child: _productsPanel()),
            SizedBox(width: 380, child: _cartPanel()),
          ],
        );
      }
      return Column(
        children: [
          Expanded(flex: 4, child: _productsPanel()),
          Expanded(flex: 6, child: _cartPanel()),
        ],
      );
    });
  }
}
