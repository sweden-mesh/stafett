import 'package:flutter/material.dart';

import 'src/ui/theme/stafett_theme.dart';

void main() {
  runApp(const StafettApp());
}

class StafettApp extends StatelessWidget {
  const StafettApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Stafett',
      theme: StafettTheme.light,
      darkTheme: StafettTheme.dark,
      home: const Scaffold(body: Center(child: Text('Stafett'))),
    );
  }
}
