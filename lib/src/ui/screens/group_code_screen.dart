import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

import '../../radio/group_link.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';

/// A private group's QR code, for someone standing beside the phone: their phone's camera reads
/// it and offers to join. The code holds the group's link, name and key, as MeshCore's own app
/// writes it. Nothing leaves the phone from here.
class GroupCodeScreen extends StatelessWidget {
  const GroupCodeScreen({super.key, required this.group});

  final GroupLink group;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final code = QrImage(QrCode.fromData(data: group.link, errorCorrectLevel: QrErrorCorrectLevel.M));
    return Scaffold(
      appBar: AppBar(title: Text(group.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Space.m),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: AspectRatio(
                  aspectRatio: 1,
                  // Black on white by day and by night: it is what a camera reads best.
                  child: Semantics(
                    label: strings.groupCodeRead(group.name),
                    image: true,
                    child: CustomPaint(key: const Key('group-code'), painter: _CodePainter(code)),
                  ),
                ),
              ),
            ),
            const SizedBox(height: Space.l),
            Text(strings.groupCodeWhat, key: const Key('group-code-what'), style: StafettType.body.copyWith(color: colors.ink)),
          ],
        ),
      ),
    );
  }
}

class _CodePainter extends CustomPainter {
  const _CodePainter(this.code);

  final QrImage code;

  /// The white edge a code needs around it, in modules.
  static const int quiet = 4;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF));
    final module = size.shortestSide / (code.moduleCount + 2 * quiet);
    final dark = Paint()..color = const Color(0xFF000000);
    for (var row = 0; row < code.moduleCount; row++) {
      for (var column = 0; column < code.moduleCount; column++) {
        if (!code.isDark(row, column)) continue;
        // A hair wider than a module, so that no white line shows between two dark ones.
        canvas.drawRect(Rect.fromLTWH((column + quiet) * module, (row + quiet) * module, module + 0.5, module + 0.5), dark);
      }
    }
  }

  @override
  bool shouldRepaint(_CodePainter old) => old.code != code;
}
