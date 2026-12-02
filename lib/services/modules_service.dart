import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../domain/modules.dart';

/// The company's optional modules, saved in its settings.
///
/// Until MLK License (phase 7) delivers signed licences, every module is
/// licensed: only [ModuleStatus.planned] modules stay closed.
class ModulesService {
  ModulesService([this.db]);

  final AppDatabase? db;

  static const enabledKey = 'modules.enabled';
  static const activityKey = 'business.activity';

  /// Current state; screens listen to it.
  final state = ValueNotifier<ModuleState>(ModuleState(
      licensed: MlkModule.values.toSet(), enabled: defaultEnabledModules));

  /// Activity chosen in the wizard (null: never chosen).
  final activity = ValueNotifier<BusinessActivity?>(null);

  bool isActive(MlkModule m) => state.value.isActive(m);

  /// Called by services before doing what belongs to [m].
  void require(MlkModule m) {
    if (!isActive(m)) throw ModuleDisabledException(m);
  }

  Future<void> load() async {
    final raw = await db?.readSetting(enabledKey);
    if (raw != null) {
      state.value = ModuleState(
          licensed: state.value.licensed, enabled: ModuleState.decodeEnabled(raw));
    }
    final a = await db?.readSetting(activityKey);
    activity.value = BusinessActivity.values.where((v) => v.name == a).firstOrNull;
  }

  Future<void> _save(ModuleState s) async {
    state.value = s;
    await db?.writeSetting(enabledKey, s.encodeEnabled());
  }

  /// [openTransactions]: unsettled items of [m] counted by the caller
  /// (customers still owing money for credit sales…).
  Future<ModuleCheck> setEnabled(MlkModule m, bool on, {int openTransactions = 0}) async {
    final s = state.value;
    final check = on ? s.canEnable(m) : s.canDisable(m, openTransactions: openTransactions);
    if (!check.allowed) return check;
    await _save(on ? s.enable(m) : s.disable(m, openTransactions: openTransactions));
    return check;
  }

  /// First-start wizard (or later): saves the activity and turns on its
  /// modules. Nothing already on is turned off, no data is touched.
  Future<void> chooseActivity(BusinessActivity a) async {
    activity.value = a;
    await db?.writeSetting(activityKey, a.name);
    await _save(state.value.applyActivity(a));
  }
}
