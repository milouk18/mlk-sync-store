import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/modules.dart';

ModuleState _all({Set<MlkModule> enabled = const {}}) =>
    ModuleState(licensed: MlkModule.values.toSet(), enabled: enabled);

void main() {
  test('the 44 modules all have a spec with three names', () {
    expect(MlkModule.values.length, 44);
    for (final m in MlkModule.values) {
      final s = moduleSpecs[m];
      expect(s, isNotNull, reason: m.name);
      expect(s!.ar.trim(), isNotEmpty, reason: m.name);
      expect(s.fr.trim(), isNotEmpty, reason: m.name);
      expect(s.en.trim(), isNotEmpty, reason: m.name);
      expect(s.requires.contains(m), isFalse, reason: '${m.name} needs itself');
    }
  });

  test('a module is never offered as ready when it is only planned', () {
    final s = _all();
    expect(s.canEnable(MlkModule.restaurant).refusal, ModuleRefusal.notAvailable);
    // Even if a damaged setting lists it as enabled, it is not active.
    final forced = _all(enabled: {MlkModule.restaurant});
    expect(forced.isActive(MlkModule.restaurant), isFalse);
  });

  test('not licensed: cannot be enabled, not active', () {
    const s = ModuleState(licensed: {}, enabled: {MlkModule.creditSales});
    expect(s.canEnable(MlkModule.creditSales).refusal, ModuleRefusal.notLicensed);
    expect(s.isActive(MlkModule.creditSales), isFalse);
  });

  test('enable and disable a ready module; disabling keeps nothing else', () {
    var s = _all();
    s = s.enable(MlkModule.creditSales);
    expect(s.isActive(MlkModule.creditSales), isTrue);
    s = s.disable(MlkModule.creditSales);
    expect(s.isActive(MlkModule.creditSales), isFalse);
    expect(s.enabled, isEmpty);
  });

  test('open debts stop disabling credit sales', () {
    final s = _all(enabled: {MlkModule.creditSales});
    final c = s.canDisable(MlkModule.creditSales, openTransactions: 3);
    expect(c.refusal, ModuleRefusal.activeTransactions);
    expect(() => s.disable(MlkModule.creditSales, openTransactions: 3), throwsStateError);
  });

  test('dependencies are checked both ways', () {
    // Ads need the customer display (partial = can be enabled).
    final off = _all();
    final c = off.canEnable(MlkModule.displayAds);
    // Ads are planned: refused before looking at dependencies.
    expect(c.refusal, ModuleRefusal.notAvailable);

    // A module needed by another enabled one cannot be turned off.
    final s = _all(enabled: {MlkModule.creditSales, MlkModule.installments});
    final d = s.canDisable(MlkModule.creditSales);
    expect(d.refusal, ModuleRefusal.neededByOthers);
    expect(d.others, [MlkModule.installments]);
  });

  test('every dependency exists and there is no loop', () {
    for (final m in MlkModule.values) {
      final seen = <MlkModule>{};
      void walk(MlkModule x) {
        for (final d in moduleSpecs[x]!.requires) {
          expect(d, isNot(m), reason: 'loop through ${m.name}');
          if (seen.add(d)) walk(d);
        }
      }

      walk(m);
    }
  });

  test('activity wizard enables only licensed, built modules', () {
    final s = _all().applyActivity(BusinessActivity.supermarket);
    expect(s.isActive(MlkModule.creditSales), isTrue);
    expect(s.isActive(MlkModule.expiry), isTrue);
    expect(s.enabled.contains(MlkModule.loyalty), isFalse); // planned
    for (final m in s.enabled) {
      expect(moduleSpecs[m]!.available, isTrue, reason: m.name);
    }
    const none = ModuleState(licensed: {}, enabled: {});
    expect(none.applyActivity(BusinessActivity.supermarket).enabled, isEmpty);
  });

  test('changing activity later never turns modules off', () {
    final s = _all(enabled: {MlkModule.mobileSync})
        .applyActivity(BusinessActivity.custom);
    expect(s.enabled, {MlkModule.mobileSync});
  });

  test('every activity has a preset', () {
    for (final a in BusinessActivity.values) {
      expect(activityPresets.containsKey(a), isTrue, reason: a.name);
    }
    expect(BusinessActivity.values.length, 19);
  });

  test('saved setting round-trips and survives bad or newer text', () {
    final s = _all(enabled: {MlkModule.creditSales, MlkModule.expiry});
    expect(ModuleState.decodeEnabled(s.encodeEnabled()), s.enabled);
    expect(ModuleState.decodeEnabled(null), isEmpty);
    expect(ModuleState.decodeEnabled('not json'), isEmpty);
    expect(ModuleState.decodeEnabled('{"a":1}'), isEmpty);
    expect(ModuleState.decodeEnabled('["expiry","fromTheFuture",3]'), {MlkModule.expiry});
  });

  test('names follow the language, Arabic by default', () {
    final s = moduleSpecs[MlkModule.creditSales]!;
    expect(s.name('fr'), 'Vente à crédit');
    expect(s.name('en'), 'Credit sales');
    expect(s.name('ar'), 'البيع بالدين');
    expect(s.name('xx'), 'البيع بالدين');
  });
}
