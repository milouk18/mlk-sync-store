import 'package:flutter/material.dart';

import '../../services/catalog_service.dart';
import '../common.dart';
import '../products/product_edit_page.dart';
import '../services_scope.dart';

/// What a scanned or typed code turned into.
sealed class ScanOutcome {
  const ScanOutcome();
}

class ScanFound extends ScanOutcome {
  const ScanFound(this.view);
  final ProductView view;
}

class ScanArchived extends ScanOutcome {
  const ScanArchived(this.view);
  final ProductView view;
}

class ScanUnknown extends ScanOutcome {
  const ScanUnknown(this.code);
  final String code;
}

/// Looks the code up as text (exact, then the UPC-A/EAN-13 spelling).
Future<ScanOutcome> lookupCode(CatalogService catalog, String code) async {
  final v = await catalog.findByBarcode(code);
  if (v == null) return ScanUnknown(code);
  return v.product.archived ? ScanArchived(v) : ScanFound(v);
}

/// Unknown code: shows the number read and offers to create a product
/// with it. Returns the new product, or null.
Future<ProductView?> offerNewProduct(BuildContext context, String code) async {
  final t = context.t;
  final add = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(t['unknownCode']),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t['unknownCodeBody']),
        const SizedBox(height: 8),
        SelectableText(code,
            key: const Key('unknownCodeValue'),
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: 1)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
        FilledButton.icon(
          key: const Key('addWithCode'),
          onPressed: () => Navigator.pop(d, true),
          icon: const Icon(Icons.add),
          label: Text(t['addWithCode']),
        ),
      ],
    ),
  );
  if (add != true || !context.mounted) return null;
  final services = ServicesScope.of(context);
  final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => ProductEditPage(initialBarcode: code)));
  if (id == null) return null;
  return services.catalog.productView(id);
}
