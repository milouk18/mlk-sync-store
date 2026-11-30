import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'i18n.dart';

/// إعدادات البرنامج: اللغة، الألوان، الخلفية، هوامش الربح
class AppState extends ChangeNotifier {
  late SharedPreferences _p;

  String lang = 'ar';
  int colorIndex = 0;
  int backgroundIndex = 1;
  bool dark = false;
  String storeName = 'MLK Sync Store';
  double marginRetail = 30;
  double marginSemi = 20;
  double marginWholesale = 10;

  static const colors = <Color>[
    Color(0xFF0B5FFF),
    Color(0xFF00897B),
    Color(0xFF5E35B1),
    Color(0xFFC62828),
    Color(0xFFEF6C00),
    Color(0xFF2E7D32),
    Color(0xFF37474F),
    Color(0xFFAD1457),
  ];

  static const backgroundKeys = [
    'bg_plain',
    'bg_soft',
    'bg_diagonal',
    'bg_dots',
    'bg_waves',
    'bg_bubbles',
  ];

  Color get seed => colors[colorIndex.clamp(0, colors.length - 1)];

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    lang = _p.getString('lang') ?? 'ar';
    colorIndex = _p.getInt('color') ?? 0;
    backgroundIndex = _p.getInt('bg') ?? 1;
    dark = _p.getBool('dark') ?? false;
    storeName = _p.getString('store') ?? 'MLK Sync Store';
    marginRetail = _p.getDouble('m_retail') ?? 30;
    marginSemi = _p.getDouble('m_semi') ?? 20;
    marginWholesale = _p.getDouble('m_wholesale') ?? 10;
    I18n.lang = lang;
  }

  void setLang(String v) {
    lang = v;
    I18n.lang = v;
    _p.setString('lang', v);
    notifyListeners();
  }

  void setColor(int i) {
    colorIndex = i;
    _p.setInt('color', i);
    notifyListeners();
  }

  void setBackground(int i) {
    backgroundIndex = i;
    _p.setInt('bg', i);
    notifyListeners();
  }

  void setDark(bool v) {
    dark = v;
    _p.setBool('dark', v);
    notifyListeners();
  }

  void setStoreName(String v) {
    storeName = v.trim().isEmpty ? 'MLK Sync Store' : v.trim();
    _p.setString('store', storeName);
    notifyListeners();
  }

  void setMargins({double? retail, double? semi, double? wholesale}) {
    if (retail != null) {
      marginRetail = retail;
      _p.setDouble('m_retail', retail);
    }
    if (semi != null) {
      marginSemi = semi;
      _p.setDouble('m_semi', semi);
    }
    if (wholesale != null) {
      marginWholesale = wholesale;
      _p.setDouble('m_wholesale', wholesale);
    }
    notifyListeners();
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
      : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
