import 'dart:math';

import 'package:flutter/material.dart';

/// What Yankı's settings are built of: cards of rows on a quiet ground.
abstract final class SetColors {
  static const ground = Color(0xFF0A0E16);
  static const side = Color(0xFF0E131E);
  static const card = Color(0xFF131A27);
  static const raised = Color(0xFF1C2536);
  static const line = Color(0x14FFFFFF);
  static const accent = Color(0xFF5AA9FF);
  static const text = Color(0xFFEFF4FB);
  static const muted = Color(0xFF9BAAC0);
  static const good = Color(0xFF5FD39A);
  static const warn = Color(0xFFFFC56B);
  static const bad = Color(0xFFFF8E8E);
}

const _mutedText = TextStyle(
  fontSize: 12.5,
  height: 1.45,
  color: SetColors.muted,
);

/// Rows that belong together, a hairline between them, under a small title.
class SetCard extends StatelessWidget {
  const SetCard({
    super.key,
    this.title,
    this.action,
    this.note,
    required this.children,
  });
  final String? title, note;
  final Widget? action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null || action != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 0, 10),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title ?? '',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                ?action,
              ],
            ),
          ),
        Material(
          color: SetColors.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: SetColors.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, child) in children.indexed) ...[
                if (i > 0)
                  const Divider(
                    height: 1,
                    thickness: 1,
                    indent: 18,
                    color: SetColors.line,
                  ),
                child,
              ],
            ],
          ),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
            child: Text(note!, style: _mutedText),
          ),
      ],
    ),
  );
}

/// One setting: its name, a line on what it does, and what changes it.
/// Where there is no room beside the words ([wide], or a narrow window) it
/// goes under them.
class SetRow extends StatelessWidget {
  const SetRow(
    this.title,
    this.detail,
    this.control, {
    super.key,
    this.tone,
    this.wide = false,
    this.onTap,
  });
  final String title, detail;
  final Widget control;

  /// The detail's colour when it says something is wrong, or done.
  final Color? tone;
  final bool wide;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    excludeFromSemantics: true,
    canRequestFocus: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 16, 14),
      child: LayoutBuilder(
        builder: (context, box) {
          final words = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (detail.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(detail, style: _mutedText.copyWith(color: tone)),
              ],
            ],
          );
          if (wide || (box.maxWidth < 420 && onTap == null)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [words, const SizedBox(height: 12), control],
            );
          }
          return Row(
            children: [
              Expanded(child: words),
              const SizedBox(width: 24),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * .64),
                child: control,
              ),
            ],
          );
        },
      ),
    ),
  );
}

/// On or off; the whole row is the switch.
class SetSwitch extends StatelessWidget {
  const SetSwitch(
    this.title,
    this.detail,
    this.value,
    this.onChanged, {
    super.key,
    this.tone,
  });
  final String title, detail;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? tone;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: SetRow(
      title,
      detail,
      SetToggle(value: value, onChanged: onChanged),
      tone: tone,
      onTap: onChanged == null ? null : () => onChanged!(!value),
    ),
  );
}

class SetToggle extends StatelessWidget {
  const SetToggle({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 44,
    height: 28,
    child: FittedBox(
      child: Switch(
        value: value,
        onChanged: onChanged,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        thumbIcon: const WidgetStatePropertyAll(Icon(null)),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        inactiveTrackColor: const Color(0xFF344058),
        inactiveThumbColor: const Color(0xFFDDE6F3),
        activeTrackColor: SetColors.accent,
        activeThumbColor: Colors.white,
      ),
    ),
  );
}

/// One of many: what is chosen, and the rest in a menu.
class SetMenu extends StatelessWidget {
  const SetMenu(this.value, this.options, this.onChanged, {super.key});
  final String value;

  /// Value → what it shows; a [value] not among them is shown as it is.
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final all = {...options, if (!options.containsKey(value)) value: value};
    return LayoutBuilder(
      builder: (context, box) => _menu(all, min(250, box.maxWidth - 42)),
    );
  }

  /// [room]: the widest a name may be; beside it stand the arrow (20) and
  /// the edges (22), in a narrow window too.
  Widget _menu(Map<String, String> all, double room) => Container(
    height: 36,
    constraints: const BoxConstraints(maxWidth: 302),
    padding: const EdgeInsets.only(left: 14, right: 8),
    decoration: BoxDecoration(
      color: SetColors.raised,
      borderRadius: BorderRadius.circular(10),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: value,
        isDense: true,
        dropdownColor: SetColors.raised,
        borderRadius: BorderRadius.circular(12),
        focusColor: Colors.transparent,
        menuMaxHeight: 420,
        icon: const Icon(
          Icons.expand_more_rounded,
          size: 20,
          color: SetColors.muted,
        ),
        style: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 13.5,
          color: SetColors.text,
        ),
        items: [
          for (final MapEntry(:key, :value) in all.entries)
            DropdownMenuItem(
              value: key,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: room),
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
        onChanged: (v) => v == null ? null : onChanged(v),
      ),
    ),
  );
}

/// One of a few, all in sight.
class SetSegments extends StatelessWidget {
  const SetSegments(this.value, this.options, this.onChanged, {super.key});
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => FittedBox(
    // Large letters: smaller, never past the edge.
    fit: BoxFit.scaleDown,
    child: Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: SetColors.raised,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final MapEntry(key: id, value: name) in options.entries)
            Semantics(
              inMutuallyExclusiveGroup: true,
              selected: id == value,
              button: true,
              child: Material(
                color: id == value
                    ? const Color(0xFF39486A)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => onChanged(id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    child: Text(
                      name,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        color: id == value ? SetColors.text : SetColors.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// One of a few that need a word of their own: the chosen one ringed.
class SetChoice extends StatelessWidget {
  const SetChoice({
    super.key,
    required this.title,
    required this.detail,
    required this.chosen,
    required this.onTap,
    this.badge,
  });
  final String title, detail;
  final bool chosen;
  final VoidCallback onTap;
  final Widget? badge;

  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    selected: chosen,
    button: true,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 13, 16, 13),
        child: Row(
          children: [
            Icon(
              chosen
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 20,
              color: chosen ? SetColors.accent : const Color(0xFF5D6C86),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(detail, style: _mutedText),
                ],
              ),
            ),
            if (badge != null) ...[const SizedBox(width: 16), badge!],
          ],
        ),
      ),
    ),
  );
}

/// A state in a word: ready, or not.
class SetBadge extends StatelessWidget {
  const SetBadge(this.text, {super.key, required this.good});
  final String text;
  final bool good;

  @override
  Widget build(BuildContext context) {
    final color = good ? SetColors.good : SetColors.warn;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          good ? Icons.check_circle_rounded : Icons.error_outline_rounded,
          size: 15,
          color: color,
        ),
        const SizedBox(width: 6),
        Text(
          text,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: color,
          ),
        ),
      ],
    );
  }
}

class SetField extends StatelessWidget {
  const SetField({
    super.key,
    required this.controller,
    required this.onDone,
    this.hint,
    this.secret = false,
    this.most,
    this.width = 240,
    this.saveOutside = true,
  });
  final TextEditingController controller;
  final VoidCallback onDone;
  final String? hint;
  final bool secret, saveOutside;
  final int? most;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: TextField(
      controller: controller,
      obscureText: secret,
      maxLength: most,
      style: const TextStyle(fontSize: 13.5),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: SetColors.raised,
        counterText: '',
        hintText: hint,
        hintStyle: const TextStyle(color: Color(0xFF7787A0)),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 11,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: SetColors.accent, width: 1.5),
        ),
      ),
      onSubmitted: (_) => onDone(),
      onTapOutside: saveOutside ? (_) => onDone() : null,
    ),
  );
}

class SetWait extends StatelessWidget {
  const SetWait({super.key});
  @override
  Widget build(BuildContext context) => const SizedBox(
    width: 18,
    height: 18,
    child: CircularProgressIndicator(strokeWidth: 2),
  );
}
