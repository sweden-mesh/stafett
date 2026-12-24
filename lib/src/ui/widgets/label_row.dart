import 'package:flutter/material.dart';

/// Whether the phone's text is set so large (over 1.6 times) that a label and its value no longer
/// fit beside each other: the value then goes under the label, instead of either breaking in a word.
bool labelsStacked(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) > 16;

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
