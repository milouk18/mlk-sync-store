import 'package:flutter/material.dart';

import '../domain/money.dart';
import '../domain/pricing.dart';
import '../l10n/app_localizations.dart';

extension UiContext on BuildContext {
  AppLocalizations get t => AppLocalizations.of(this);
  String get lang => Localizations.localeOf(this).languageCode;

  /// `180 دج` / `180 DA` in the user's language.
  String dzd(int centimes) => formatDzd(centimes, lang);

  void toast(String message) => ScaffoldMessenger.of(this)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// True on a screen opened on top of another (it has a title bar with a
/// back arrow): the screen does not repeat its title inside.
bool openedOnTop(BuildContext context) => ModalRoute.of(context)?.isFirst == false;

String tierLabel(AppLocalizations t, PriceTier tier) => t[tier.name];

String fmtDate(DateTime? d) => d == null
    ? '—'
    : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

Future<bool> confirmDialog(BuildContext context,
    {required String title, required String body, required String ok}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(context.t['cancel'])),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
      ],
    ),
  );
  return r ?? false;
}
