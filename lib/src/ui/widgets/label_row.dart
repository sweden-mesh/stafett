import 'package:flutter/material.dart';

/// Whether a label and its value no longer fit beside each other, the phone's text being too large for
/// its width: the value then goes under the label, instead of either breaking in a word. That is over
/// 1.57 times the usual text on a 390 wide phone, 1.45 on 360 and 1.29 on 320.
bool labelsStacked(BuildContext context) => MediaQuery.sizeOf(context).width / MediaQuery.textScalerOf(context).scale(1) < 248;

/// A label at the left and its value at the right, or under it: see [labelsStacked].
class LabelRow extends StatelessWidget {
  const LabelRow({super.key, required this.label, required this.value, required this.beside});

  final Widget label;
  final Widget value;

  /// The two on one line, at the usual text sizes.
  final Widget Function(Widget label, Widget value) beside;

  @override
  Widget build(BuildContext context) => labelsStacked(context)
      ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [label, value])
      : beside(label, value);
}
