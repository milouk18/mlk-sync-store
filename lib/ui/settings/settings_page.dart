import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../domain/permissions.dart';
import '../../l10n/app_localizations.dart';
import '../../services/backup_service.dart';
import '../appearance.dart';
import '../locale_controller.dart';
import '../prefs.dart';
import 'devices_test_page.dart';
import 'layout_settings_page.dart';
import 'users_page.dart';
import 'shortcuts_page.dart';
import '../modules/modules_page.dart';
import '../services_scope.dart';
import '../theme.dart';

/// Settings: appearance (mode, color, background, text size), language and
/// backups.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.appearance, required this.locale});

  final AppearanceController appearance;
  final LocaleController locale;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Future<List<StoredBackup>>? _backups;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _backups ??= _loadBackups();
  }

  Future<List<StoredBackup>> _loadBackups() async {
    try {
      return await ServicesScope.of(context).backup.list();
    } catch (_) {
      return const [];
    }
  }

  void _refreshBackups() => setState(() => _backups = _loadBackups());

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Runs [work] behind a «please wait» dialog.
  Future<T?> _busy<T>(Future<T> Function() work) async {
    final t = AppLocalizations.of(context);
    final nav = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(children: [
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator()),
            const SizedBox(width: 16),
            Expanded(child: Text(t['backupWorking'])),
          ]),
        ),
      ),
    );
    try {
      return await work();
    } on BackupException catch (e) {
      _snack(t['err_${e.error.name}']);
      return null;
    } catch (e) {
      _snack('${t['backupFailed']}: $e');
      return null;
    } finally {
      nav.pop();
    }
  }

  // ── backups ────────────────────────────────────────────────────────

  Future<void> _backupNow() async {
    final t = AppLocalizations.of(context);
    final password = await showDialog<String>(
      context: context,
      builder: (c) => _PasswordDialog(
        title: t['backupNow'],
        label: t['backupPassword'],
        hint: t['backupPasswordHint'],
        note: t['backupNoPasswordNote'],
        warnWhenFilled: t['backupPasswordWarn'],
        confirm: t['save'],
        optional: true,
      ),
    );
    if (password == null || !mounted) return;
    final services = ServicesScope.of(context);
    final saved = await _busy(() =>
        services.backup.saveToFolder(password: password.isEmpty ? null : password));
    if (saved == null) return;
    _refreshBackups();
    _snack('${t['backupSaved']} — ${saved.name}');
    if (Platform.isAndroid) await _share(saved);
  }

  Future<void> _share(StoredBackup b) async {
    try {
      await SharePlus.instance.share(ShareParams(
          files: [XFile(b.file.path, mimeType: 'application/octet-stream')],
          subject: 'MLK PRO — ${b.name}'));
    } catch (e) {
      _snack('${AppLocalizations.of(context)['shareFailed']}: $e');
    }
  }

  Future<void> _openFolder() async {
    final dir = await ServicesScope.of(context).backup.folder();
    if (Platform.isWindows) await Process.run('explorer', [dir.path]);
  }

  Future<void> _restoreFromFile() async {
    final file = await openFile(
      acceptedTypeGroups: Platform.isWindows
          ? const [XTypeGroup(label: 'MLK PRO', extensions: [BackupService.extension])]
          : const [],
    );
    if (file == null) return;
    await _restore(await file.readAsBytes());
  }

  Future<void> _restore(Uint8List bytes) async {
    final t = AppLocalizations.of(context);
    final services = ServicesScope.of(context);
    if (services.sendsChangesToComputer) {
      _snack(t['err_linkedPhone']);
      return;
    }
    final BackupInfo info;
    try {
      info = BackupService.inspect(bytes);
    } on BackupException catch (e) {
      _snack(t['err_${e.error.name}']);
      return;
    }
    if (info.schema > services.db.schemaVersion) {
      _snack(t['err_tooNew']);
      return;
    }
    final password = await showDialog<String>(
      context: context,
      builder: (c) => _PasswordDialog(
        title: t['restoreTitle'],
        label: t['password'],
        note: '${t['backupMadeOn']}: ${_date(info.createdAt)}\n\n${t['restoreWarn']}',
        confirm: t['restore'],
        optional: !info.protected,
        askPassword: info.protected,
      ),
    );
    if (password == null || !mounted) return;
    final ok = await _busy(() async {
      await services.backup.restore(bytes, password: password);
      return true;
    });
    if (ok != true || !mounted) return;
    // The backup carries its own accounts: everyone signs in again.
    services.auth.signOut();
    await services.auth.load();
    // The backup carries its own language and appearance.
    final db = services.db;
    widget.appearance.value = (await AppearanceController.load(db)).value;
    widget.locale.value = (await LocaleController.load(db)).value;
    _refreshBackups();
    _snack(AppLocalizations.of(context)['restoreDone']);
  }

  static String _date(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}/${two(d.month)}/${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  // ── background picture ─────────────────────────────────────────────

  Future<void> _chooseImage() async {
    final picked = await ImagePicker()
        .pickImage(source: ImageSource.gallery, maxWidth: 2560, imageQuality: 85);
    if (picked == null) return;
    final dir = await getApplicationSupportDirectory();
    final ext = picked.name.contains('.') ? picked.name.split('.').last : 'jpg';
    final dest =
        '${dir.path}${Platform.pathSeparator}background-${DateTime.now().millisecondsSinceEpoch}.$ext';
    await picked.saveTo(dest);
    final old = widget.appearance.value.imagePath;
    widget.appearance.update(
        (a) => a.copyWith(background: BackgroundKind.image, imagePath: dest));
    if (old != null && old != dest) {
      try {
        await File(old).delete();
      } catch (_) {}
    }
  }

  // ── screen ─────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return ValueListenableBuilder<Appearance>(
      valueListenable: widget.appearance,
      builder: (context, look, _) => Align(
        alignment: AlignmentDirectional.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            ..._accountSections(t),
            if (_can(Perm.settings))
            _section(t['appearance'], Icons.palette_outlined, [
              _label(t['themeMode']),
              SegmentedButton<ThemeMode>(
                key: const Key('themeMode'),
                segments: [
                  ButtonSegment(value: ThemeMode.light, icon: const Icon(Icons.light_mode_outlined), label: Text(t['modeLight'])),
                  ButtonSegment(value: ThemeMode.dark, icon: const Icon(Icons.dark_mode_outlined), label: Text(t['modeDark'])),
                  ButtonSegment(value: ThemeMode.system, icon: const Icon(Icons.brightness_auto_outlined), label: Text(t['modeSystem'])),
                ],
                selected: {look.mode},
                onSelectionChanged: (s) => widget.appearance.update((a) => a.copyWith(mode: s.first)),
              ),
              _label(t['colors']),
              Wrap(spacing: 12, runSpacing: 12, children: [
                for (final p in AccentPalette.all)
                  _ColorDot(
                    key: Key('palette-${p.id}'),
                    color: p.primary,
                    selected: p.id == look.paletteId,
                    onTap: () => widget.appearance.update((a) => a.copyWith(paletteId: p.id)),
                  ),
              ]),
              _label(t['background']),
              Wrap(spacing: 10, runSpacing: 10, children: [
                for (final kind in BackgroundKind.values)
                  _BackgroundTile(
                    key: Key('bg-${kind.name}'),
                    kind: kind,
                    look: look,
                    label: t['bg_${kind.name}'],
                    selected: look.background == kind,
                    onTap: () {
                      if (kind == BackgroundKind.image) {
                        _chooseImage();
                      } else {
                        widget.appearance.update((a) => a.copyWith(background: kind));
                      }
                    },
                  ),
              ]),
              if (look.background == BackgroundKind.image) ...[
                _label(t['imageDim']),
                Slider(
                  value: look.imageDim,
                  max: 0.9,
                  divisions: 9,
                  onChanged: (v) => widget.appearance.update((a) => a.copyWith(imageDim: v)),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                      onPressed: _chooseImage,
                      icon: const Icon(Icons.image_outlined),
                      label: Text(t['chooseImage'])),
                ),
              ],
              _label(t['textSize']),
              SegmentedButton<double>(
                key: const Key('textSize'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: 0.9, label: Text(t['textSmall'])),
                  ButtonSegment(value: 1.0, label: Text(t['textNormal'])),
                  ButtonSegment(value: 1.15, label: Text(t['textLarge'])),
                  ButtonSegment(value: 1.3, label: Text(t['textHuge'])),
                ],
                selected: {
                  const [0.9, 1.0, 1.15, 1.3].reduce((a, b) =>
                      (a - look.textScale).abs() <= (b - look.textScale).abs() ? a : b)
                },
                onSelectionChanged: (s) => widget.appearance.update((a) => a.copyWith(textScale: s.first)),
              ),
            ]),
            _section(t.language, Icons.translate, [
              ValueListenableBuilder<Locale>(
                valueListenable: widget.locale,
                builder: (context, l, _) => SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'ar', label: Text('العربية')),
                    ButtonSegment(value: 'fr', label: Text('Français')),
                    ButtonSegment(value: 'en', label: Text('English')),
                  ],
                  selected: {l.languageCode},
                  onSelectionChanged: (s) => widget.locale.value = Locale(s.first),
                ),
              ),
            ]),
            if (_can(Perm.settings))
            _section(t['posSettings'], Icons.point_of_sale, [
              for (final (key, icon, title, page) in [
                ('openShortcuts', Icons.keyboard_outlined, t['kbShortcuts'], const ShortcutsPage()),
                ('openPosLayout', Icons.grid_view, t['posSettings'], const PosLayoutPage()),
                ('openHomeLayout', Icons.apps, t['homeSettings'], const HomeLayoutPage()),
                ('openModules', Icons.extension_outlined, t['navModules'],
                    Scaffold(appBar: AppBar(title: Text(t['navModules'])), body: const ModulesPage())),
              ])
                ListTile(
                  key: Key(key),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(icon, color: Brand.primary),
                  title: Text(title),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
                ),
              _label(t['paper']),
              ValueListenableBuilder<InvoicePaper>(
                valueListenable: ServicesScope.of(context).ui.paper,
                builder: (context, p, _) => SegmentedButton<InvoicePaper>(
                  key: const Key('paper'),
                  showSelectedIcon: false,
                  segments: [
                    for (final x in InvoicePaper.values) ButtonSegment(value: x, label: Text(t['paper_${x.name}'])),
                  ],
                  selected: {p},
                  onSelectionChanged: (s) => ServicesScope.of(context).ui.paper.update(s.first),
                ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: ServicesScope.of(context).ui.beep,
                builder: (context, on, _) => SwitchListTile(
                  key: const Key('scanBeep'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(t['scanBeep']),
                  value: on,
                  onChanged: (v) => ServicesScope.of(context).ui.beep.update(v),
                ),
              ),
              ListTile(
                key: const Key('openDevicesTest'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.print_outlined, color: Brand.primary),
                title: Text(t['devicesTest']),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const DevicesTestPage())),
              ),
            ]),
            if (_can(Perm.settings))
              _section(t['shopInfo'], Icons.storefront_outlined, [const ShopInfoForm()]),
            if (_can(Perm.backupRestore))
            _section(t['backups'], Icons.backup_outlined, [
              Text(t['backupAuto']),
              const SizedBox(height: 6),
              Text(t['backupKeepOutside'], style: TextStyle(color: Brand.muted)),
              const SizedBox(height: 12),
              Wrap(spacing: 10, runSpacing: 10, children: [
                FilledButton.icon(
                    key: const Key('backupNow'),
                    onPressed: _backupNow,
                    icon: const Icon(Icons.save_alt),
                    label: Text(t['backupNow'])),
                OutlinedButton.icon(
                    key: const Key('restoreFromFile'),
                    onPressed: _restoreFromFile,
                    icon: const Icon(Icons.settings_backup_restore),
                    label: Text(t['restoreFromFile'])),
                if (Platform.isWindows)
                  OutlinedButton.icon(
                      onPressed: _openFolder,
                      icon: const Icon(Icons.folder_open_outlined),
                      label: Text(t['backupFolder'])),
              ]),
              _label(t['lastBackups']),
              FutureBuilder<List<StoredBackup>>(
                future: _backups,
                builder: (context, snap) {
                  final list = snap.data ?? const <StoredBackup>[];
                  if (list.isEmpty) {
                    return Text(t['noBackups'], style: TextStyle(color: Brand.muted));
                  }
                  return Column(children: [
                    for (final b in list.take(8))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(b.automatic ? Icons.schedule : Icons.inventory_outlined,
                            color: Brand.primary),
                        title: Text(_date(b.at)),
                        subtitle: Text(
                            '${b.automatic ? t['autoBackup'] : t['manualBackup']} · ${(b.size / 1024).ceil()} KB'),
                        trailing: Wrap(children: [
                          if (!Platform.isWindows)
                            IconButton(
                                tooltip: t['share'],
                                onPressed: () => _share(b),
                                icon: const Icon(Icons.share_outlined)),
                          IconButton(
                              tooltip: t['restore'],
                              onPressed: () async => _restore(await b.file.readAsBytes()),
                              icon: const Icon(Icons.settings_backup_restore)),
                        ]),
                      ),
                  ]);
                },
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  bool _can(Perm p) => ServicesScope.of(context).db.access.can(p);

  /// «My account» (signed in) and «Users and permissions».
  List<Widget> _accountSections(AppLocalizations t) {
    final services = ServicesScope.of(context);
    final me = services.auth.current.value;
    return [
      if (me != null)
        _section('${t['myAccount']} — ${me.name}', Icons.account_circle_outlined, [
          Wrap(spacing: 10, runSpacing: 10, children: [
            OutlinedButton.icon(
              key: const Key('changeMyCode'),
              onPressed: () => _changeMyCode(me.id),
              icon: const Icon(Icons.password),
              label: Text(t['changeMyCode']),
            ),
            OutlinedButton.icon(
              key: const Key('settingsSignOut'),
              onPressed: services.auth.signOut,
              icon: const Icon(Icons.logout),
              label: Text(t['signOut']),
            ),
          ]),
        ]),
      if (_can(Perm.manageUsers))
        _section(t['usersTitle'], Icons.admin_panel_settings_outlined, [
          ListTile(
            key: const Key('openUsers'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.group_outlined, color: Brand.primary),
            title: Text(t['usersTitle']),
            subtitle: Text(services.auth.required.value ? t['usersHint'] : t['usersNoneHint']),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UsersPage()));
              if (mounted) setState(() {});
            },
          ),
        ]),
    ];
  }

  Future<void> _changeMyCode(String id) async {
    final t = AppLocalizations.of(context);
    final a = TextEditingController(), b = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(t['changeMyCode']),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: a, obscureText: true, decoration: InputDecoration(labelText: t['loginCode'], helperText: t['usersCodeRule'])),
          TextField(controller: b, obscureText: true, decoration: InputDecoration(labelText: t['usersCodeAgain'])),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(t['save'])),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (a.text != b.text) return _snack(t['usersCodeMismatch']);
    try {
      await ServicesScope.of(context).auth.setCode(id, a.text.trim());
      _snack(t['saved']);
    } catch (_) {
      _snack(t['usersCodeRule']);
    }
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
      );

  Widget _section(String title, IconData icon, List<Widget> children) => Card(
        margin: const EdgeInsets.only(bottom: 16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(icon, color: Brand.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              ),
            ]),
            ...children,
          ]),
        ),
      );
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({super.key, required this.color, required this.selected, required this.onTap});
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
                color: selected ? Theme.of(context).colorScheme.onSurface : Colors.transparent,
                width: 3),
          ),
          child: selected ? const Icon(Icons.check, color: Colors.white) : null,
        ),
      );
}

class _BackgroundTile extends StatelessWidget {
  const _BackgroundTile({
    super.key,
    required this.kind,
    required this.look,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final BackgroundKind kind;
  final Appearance look;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hasImage = look.imagePath != null && File(look.imagePath!).existsSync();
    final preview = kind == BackgroundKind.image && !hasImage
        ? ColoredBox(
            color: Brand.ground,
            child: Icon(Icons.add_photo_alternate_outlined, color: Brand.muted))
        : AppBackground(
            appearance: look.copyWith(background: kind),
            child: const SizedBox.expand(),
          );
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 96,
        child: Column(children: [
          Container(
            height: 64,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: selected ? Brand.primary : Brand.border, width: selected ? 3 : 1),
            ),
            child: preview,
          ),
          const SizedBox(height: 4),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w700 : null)),
        ]),
      ),
    );
  }
}

/// Asks a password. Returns null when cancelled, '' when left empty.
class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({
    required this.title,
    required this.label,
    required this.confirm,
    this.hint,
    this.note,
    this.warnWhenFilled,
    this.optional = true,
    this.askPassword = true,
  });

  final String title, label, confirm;
  final String? hint, note, warnWhenFilled;
  final bool optional, askPassword;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _ctrl = TextEditingController();
  bool _hidden = true;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final filled = _ctrl.text.isNotEmpty;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (widget.note != null) Text(widget.note!),
          if (widget.askPassword) ...[
            const SizedBox(height: 12),
            TextField(
              key: const Key('backupPasswordField'),
              controller: _ctrl,
              obscureText: _hidden,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: widget.label,
                hintText: widget.hint,
                suffixIcon: IconButton(
                    onPressed: () => setState(() => _hidden = !_hidden),
                    icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined)),
              ),
            ),
            if (filled && widget.warnWhenFilled != null) ...[
              const SizedBox(height: 8),
              Text(widget.warnWhenFilled!, style: const TextStyle(color: Brand.danger)),
            ],
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t['cancel'])),
        FilledButton(
          key: const Key('passwordConfirm'),
          onPressed: !widget.optional && !filled ? null : () => Navigator.pop(context, _ctrl.text),
          child: Text(widget.confirm),
        ),
      ],
    );
  }
}

/// Shop name, phone, address and invoice footer (printed on invoices and
/// shown on the customer display).
class ShopInfoForm extends StatefulWidget {
  const ShopInfoForm({super.key});

  @override
  State<ShopInfoForm> createState() => _ShopInfoFormState();
}

class _ShopInfoFormState extends State<ShopInfoForm> {
  static const keys = ['shop.name', 'shop.phone', 'shop.address', 'shop.footer'];
  final ctrls = {for (final k in keys) k: TextEditingController()};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final db = ServicesScope.of(context).db;
    for (final k in keys) {
      db.readSetting(k).then((v) {
        if (mounted && v != null && ctrls[k]!.text.isEmpty) ctrls[k]!.text = v;
      });
    }
  }

  @override
  void dispose() {
    for (final c in ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final db = ServicesScope.of(context).db;
    final labels = {
      'shop.name': t['shopName'],
      'shop.phone': t['shopPhone'],
      'shop.address': t['shopAddress'],
      'shop.footer': t['shopFooter'],
    };
    return Column(children: [
      for (final k in keys)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(
            key: Key(k),
            controller: ctrls[k],
            decoration: InputDecoration(labelText: labels[k]),
            onChanged: (v) => db.writeSetting(k, v.trim()),
          ),
        ),
    ]);
  }
}
