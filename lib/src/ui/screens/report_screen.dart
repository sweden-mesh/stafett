import 'package:flutter/material.dart';

import '../../report/reports.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';

/// A report before it leaves the phone: the whole text, as it will be sent, and one button that
/// hands it to the phone for the person to send. Nothing is sent from here.
///
/// With [kept] it is the report of an error, as it was kept. Without, it is the one a person sends
/// by hand: the same facts, and two lines of their own, which are in the text as they type them.
class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key, required this.reports, this.kept});

  final Reports reports;
  final String? kept;

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  final TextEditingController _did = TextEditingController();
  final TextEditingController _happened = TextEditingController();
  bool _noWay = false;
  bool _sending = false;

  @override
  void dispose() {
    _did.dispose();
    _happened.dispose();
    super.dispose();
  }

  Future<void> _send(String text) async {
    if (_sending) return;
    setState(() => _sending = true);
    final handed = await widget.reports.send(text);
    if (!mounted) return;
    setState(() {
      _sending = false;
      _noWay = !handed;
    });
    if (handed) Navigator.of(context).pop();
  }

  /// A question and the line to answer it on. The question stands over the line, so that it is
  /// still there when the line is written.
  Widget _field(TextEditingController controller, String asks, Key key) {
    final colors = StafettColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Text(asks, style: StafettType.bodyBold.copyWith(color: colors.ink))),
          const SizedBox(height: Space.s),
          Semantics(
            label: asks,
            child: TextField(
              key: key,
              controller: controller,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              style: StafettType.body.copyWith(color: colors.ink),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final text = widget.kept ?? widget.reports.written(did: _did.text, happened: _happened.text);
    return Scaffold(
      appBar: AppBar(title: Text(strings.reportSend)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.l),
              children: [
                Padding(
                  // Short of the right edge, so that a line is not too long to read.
                  padding: const EdgeInsets.only(right: Space.s),
                  child: Text(strings.reportWhat, key: const Key('report-what'), style: StafettType.body.copyWith(color: colors.ink)),
                ),
                if (widget.kept == null) ...[
                  _field(_did, strings.reportDid, const Key('report-did')),
                  _field(_happened, strings.reportHappened, const Key('report-happened')),
                ],
                const SizedBox(height: Space.l),
                Divider(height: Shape.hairline, thickness: Shape.hairline, color: colors.divider),
                const SizedBox(height: Space.m),
                // Every character as wide as the next: it is read by whoever mends the app.
                Text(
                  text,
                  key: const Key('report-text'),
                  style: StafettType.meta.copyWith(color: colors.ink, fontFamily: StafettType.mono),
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_noWay)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.s),
                      child: Text(
                        strings.reportNoWay,
                        key: const Key('report-no-way'),
                        style: StafettType.metaBold.copyWith(color: colors.warning),
                      ),
                    ),
                  FilledButton(
                    key: const Key('report-send-this'),
                    onPressed: _sending ? null : () => _send(text),
                    child: Text(strings.reportSendThis),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
