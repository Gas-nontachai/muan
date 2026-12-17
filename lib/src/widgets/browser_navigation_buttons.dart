import 'package:flutter/material.dart';

class BrowserNavigationButtons extends StatelessWidget {
  const BrowserNavigationButtons({
    super.key,
    required this.onBack,
    required this.onHome,
  });

  static const width = 104.0;

  final VoidCallback onBack;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        tooltip: 'ย้อนกลับ',
        icon: const Icon(Icons.arrow_back),
        onPressed: onBack,
      ),
      IconButton(
        tooltip: 'กลับหน้าหลัก',
        icon: const Icon(Icons.home_outlined),
        onPressed: onHome,
      ),
    ],
  );
}
