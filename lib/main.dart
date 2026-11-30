import 'package:flutter/material.dart';

void main() {
  runApp(const MlkSyncStoreApp());
}

class MlkSyncStoreApp extends StatelessWidget {
  const MlkSyncStoreApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MLK Sync Store',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0B6E4F)),
        useMaterial3: true,
      ),
      home: const Scaffold(
        body: Center(
          child: Text('MLK Sync Store'),
        ),
      ),
    );
  }
}
