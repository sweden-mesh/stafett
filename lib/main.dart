import 'package:flutter/material.dart';

void main() {
  runApp(const StafettApp());
}

class StafettApp extends StatelessWidget {
  const StafettApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'Stafett',
      home: Scaffold(body: Center(child: Text('Stafett'))),
    );
  }
}
