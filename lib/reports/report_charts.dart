import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';

/// Semicircular Corbel-style dial gauge with radial tick marks, gradient arc,
/// glowing indicator knob, and centered bold percentage readout.
class CorbelArcGauge extends StatelessWidget {
  const CorbelArcGauge({
    super.key,
    required this.ratio,
    required this.valueText,
    required this.subtitle,
    this.dark = true,
  });

  /// 0.0 to 1.0 progress ratio.
  final double ratio;
  final String valueText;
  final String subtitle;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final clamped = ratio.clamp(0.0, 1.0);
    return SizedBox(
      height: 158,
      width: double.infinity,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _ArcGaugePainter(ratio: clamped, dark: dark),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  valueText,
                  style: TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -1,
                    height: 1.05,
                    color: dark ? Colors.white : AnrColors.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: dark ? const Color(0xCCFFFFFF) : AnrColors.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ArcGaugePainter extends CustomPainter {
  const _ArcGaugePainter({required this.ratio, required this.dark});
  final double ratio;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height - 20);
    final radius = math.min(size.width / 2 - 26, size.height - 34).clamp(50.0, 125.0);
    const ticks = 31;
    final litTicks = (ratio * (ticks - 1)).round();

    // Radial tick marks around the outer rim
    for (var i = 0; i < ticks; i++) {
      final angle = math.pi - (i / (ticks - 1)) * math.pi;
      final r1 = radius + 13;
      final r2 = i % 5 == 0 ? radius + 22 : radius + 18;
      final p1 = Offset(
        center.dx + r1 * math.cos(angle),
        center.dy - r1 * math.sin(angle),
      );
      final p2 = Offset(
        center.dx + r2 * math.cos(angle),
        center.dy - r2 * math.sin(angle),
      );
      final lit = ratio > 0 && i <= litTicks;
      final tickPaint = Paint()
        ..color = (dark ? AnrColors.tileSky : AnrColors.blue)
            .withValues(alpha: lit ? 0.9 : 0.18)
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(p1, p2, tickPaint);
    }

    final rect = Rect.fromCircle(center: center, radius: radius);

    // Track arc
    final trackPaint = Paint()
      ..color = dark ? const Color(0x22FFFFFF) : AnrColors.well
      ..style = PaintingStyle.stroke
      ..strokeWidth = 15
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, math.pi, math.pi, false, trackPaint);

    // Progress arc
    if (ratio > 0.005) {
      final arcPaint = Paint()
        ..shader = LinearGradient(
          colors: dark
              ? const [AnrColors.tileSky, AnrColors.tileMint, Colors.white]
              : const [AnrColors.cyan, AnrColors.blue, AnrColors.ocean],
        ).createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 15
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, math.pi, math.pi * ratio, false, arcPaint);
    }

    // Indicator knob
    final knobAngle = math.pi - ratio * math.pi;
    final knob = Offset(
      center.dx + radius * math.cos(knobAngle),
      center.dy - radius * math.sin(knobAngle),
    );
    canvas.drawCircle(
      knob,
      9.5,
      Paint()..color = dark ? AnrColors.ocean : Colors.white,
    );
    canvas.drawCircle(
      knob,
      9.5,
      Paint()
        ..color = dark ? Colors.white : AnrColors.ocean
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8,
    );
    canvas.drawCircle(
      knob,
      3.8,
      Paint()..color = dark ? AnrColors.tileMint : AnrColors.ocean,
    );
  }

  @override
  bool shouldRepaint(covariant _ArcGaugePainter old) =>
      old.ratio != ratio || old.dark != dark;
}

class BarChartDatum {
  const BarChartDatum({
    required this.label,
    required this.primary,
    this.secondary,
    required this.primaryText,
    this.secondaryText,
    this.detail,
  });

  final String label;
  final double primary;
  final double? secondary;
  final String primaryText;
  final String? secondaryText;
  final String? detail;
}

/// Interactive Corbel-style pill bar chart with dashed gridlines, average line,
/// Ocean gradient active bar, and tap/hover detail banner.
class CorbelBarChart extends StatefulWidget {
  const CorbelBarChart({
    super.key,
    required this.items,
    required this.primaryLabel,
    this.secondaryLabel,
    required this.formatAxis,
    this.emptyText = 'No activity recorded in this range.',
  });

  final List<BarChartDatum> items;
  final String primaryLabel;
  final String? secondaryLabel;
  final String Function(double value) formatAxis;
  final String emptyText;

  @override
  State<CorbelBarChart> createState() => _CorbelBarChartState();
}

class _CorbelBarChartState extends State<CorbelBarChart> {
  int? selectedIdx;

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) {
      return SizedBox(
        height: 220,
        child: Center(
          child: Text(widget.emptyText,
              style: const TextStyle(color: AnrColors.muted)),
        ),
      );
    }

    var peak = 0.0;
    var peakIdx = 0;
    var sum = 0.0;
    for (var i = 0; i < items.length; i++) {
      final v = math.max(items[i].primary, items[i].secondary ?? 0);
      sum += items[i].primary;
      if (v >= peak) {
        peak = v;
        peakIdx = i;
      }
    }
    final activeIdx = (selectedIdx != null && selectedIdx! < items.length)
        ? selectedIdx!
        : peakIdx;
    final active = items[activeIdx];
    final maxScale = peak <= 0 ? 100.0 : peak * 1.18;
    final avg = items.isEmpty ? 0.0 : sum / items.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Active Bar Inspect Pill (Corbel floating tooltip equivalent)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AnrColors.navy,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Wrap(
            spacing: 18,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                active.label,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  _tipStat(widget.primaryLabel, active.primaryText,
                      AnrColors.tileSky),
                  if (widget.secondaryLabel != null &&
                      active.secondaryText != null)
                    _tipStat(widget.secondaryLabel!, active.secondaryText!,
                        AnrColors.tileMint),
                  if (active.detail != null)
                    Text(
                      active.detail!,
                      style: const TextStyle(
                        color: Color(0xB8FFFFFF),
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Chart Area
        SizedBox(
          height: 210,
          child: Stack(
            children: [
              // Horizontal dashed gridlines & Y-axis labels
              Positioned.fill(
                bottom: 26,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (var i = 0; i < 4; i++)
                      Row(
                        children: [
                          SizedBox(
                            width: 58,
                            child: Text(
                              widget.formatAxis(maxScale * (1 - i / 3)),
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: AnrColors.faint,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: _DashedLine(color: AnrColors.line),
                          ),
                        ],
                      ),
                  ],
                ),
              ),

              // Average reference badge
              if (avg > 0)
                Positioned(
                  right: 0,
                  top: (1 - (avg / maxScale).clamp(0.0, 1.0)) * 184 - 18,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: AnrColors.tileMint,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'avg ${widget.formatAxis(avg)}',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: AnrColors.ink,
                      ),
                    ),
                  ),
                ),

              // Pill Bars
              Positioned.fill(
                left: 68,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < items.length; i++)
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => selectedIdx = i),
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            onEnter: (_) => setState(() => selectedIdx = i),
                            child: _barColumn(
                              item: items[i],
                              maxScale: maxScale,
                              isSelected: i == activeIdx,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _barColumn({
    required BarChartDatum item,
    required double maxScale,
    required bool isSelected,
  }) {
    final pFrac = (item.primary / maxScale).clamp(0.0, 1.0);
    final sFrac = item.secondary != null
        ? (item.secondary! / maxScale).clamp(0.0, 1.0)
        : null;
    const maxBarH = 176.0;
    final pHeight = item.primary <= 0 ? 4.0 : math.max(10.0, pFrac * maxBarH);
    final sHeight = sFrac == null
        ? null
        : (item.secondary! <= 0 ? 4.0 : math.max(8.0, sFrac * maxBarH));

    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                // Primary pill bar
                AnimatedContainer(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  width: 24,
                  height: pHeight,
                  decoration: BoxDecoration(
                    gradient: isSelected
                        ? const LinearGradient(
                            colors: [
                              AnrColors.cyan,
                              AnrColors.blue,
                              AnrColors.ocean,
                            ],
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                          )
                        : null,
                    color: isSelected ? null : const Color(0x472A6F9A),
                    borderRadius: BorderRadius.circular(999),
                    border: isSelected
                        ? null
                        : Border.all(color: const Color(0x442A6F9A)),
                  ),
                  child: isSelected && pHeight >= 22
                      ? Align(
                          alignment: Alignment.topCenter,
                          child: Container(
                            width: 8,
                            height: 8,
                            margin: const EdgeInsets.only(top: 5),
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                          ),
                        )
                      : null,
                ),
                // Optional overlaid secondary (collected) inner bar
                if (sHeight != null)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 240),
                    width: 12,
                    height: math.min(sHeight, pHeight),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? AnrColors.tileMint
                          : AnrColors.up.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 18,
          child: Text(
            item.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              color: isSelected ? AnrColors.ink : AnrColors.faint,
            ),
          ),
        ),
      ],
    );
  }

  Widget _tipStat(String label, String value, Color accent) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: const TextStyle(
                      color: Color(0xB8FFFFFF),
                      fontSize: 12,
                    ),
                  ),
                  TextSpan(
                    text: value,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
}

class _DashedLine extends StatelessWidget {
  const _DashedLine({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (_, box) {
          final count = (box.maxWidth / 8).floor().clamp(1, 120);
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(
              count,
              (_) => Container(width: 4, height: 1, color: color),
            ),
          );
        },
      );
}

class DonutSegment {
  const DonutSegment({
    required this.label,
    required this.value,
    required this.formattedValue,
    required this.color,
  });

  final String label;
  final double value;
  final String formattedValue;
  final Color color;
}

/// Corbel segmented donut chart with interactive legend and centered percentage.
class CorbelDonutChart extends StatefulWidget {
  const CorbelDonutChart({
    super.key,
    required this.segments,
    required this.totalFormatted,
    required this.totalCaption,
  });

  final List<DonutSegment> segments;
  final String totalFormatted;
  final String totalCaption;

  @override
  State<CorbelDonutChart> createState() => _CorbelDonutChartState();
}

class _CorbelDonutChartState extends State<CorbelDonutChart> {
  int? focused;

  @override
  Widget build(BuildContext context) {
    final total = widget.segments.fold<double>(0, (s, x) => s + x.value);
    var dominant = 0;
    for (var i = 0; i < widget.segments.length; i++) {
      if (widget.segments[i].value > widget.segments[dominant].value) {
        dominant = i;
      }
    }
    final active = focused ?? dominant;
    final activeSeg =
        widget.segments.isEmpty ? null : widget.segments[active];
    final activePct = (total <= 0 || activeSeg == null)
        ? 0
        : ((activeSeg.value / total) * 100).round();

    return LayoutBuilder(builder: (context, box) {
      final stack = box.maxWidth < 360;
      final ring = SizedBox(
        width: 152,
        height: 152,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _DonutPainter(
                  segments: widget.segments,
                  total: total,
                  focused: focused,
                ),
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  total <= 0 ? '0%' : '$activePct%',
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.6,
                    color: AnrColors.ink,
                  ),
                ),
                Text(
                  activeSeg?.label ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AnrColors.faint,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      );

      final legend = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.totalFormatted,
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
              color: AnrColors.ink,
            ),
          ),
          Text(
            widget.totalCaption,
            style: const TextStyle(
              fontSize: 12,
              color: AnrColors.faint,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < widget.segments.length; i++)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => focused = i),
              onExit: (_) => setState(() => focused = null),
              child: GestureDetector(
                onTap: () => setState(() => focused = focused == i ? null : i),
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 160),
                  opacity: focused == null || focused == i ? 1 : 0.4,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(
                      color: focused == i ? AnrColors.well : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: widget.segments[i].color,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.segments[i].label,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AnrColors.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          widget.segments[i].formattedValue,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AnrColors.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );

      if (stack) {
        return Column(
          children: [ring, const SizedBox(height: 16), legend],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: legend),
          const SizedBox(width: 16),
          ring,
        ],
      );
    });
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({
    required this.segments,
    required this.total,
    required this.focused,
  });

  final List<DonutSegment> segments;
  final double total;
  final int? focused;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) / 2 - 14;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Background well ring
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = AnrColors.well
        ..style = PaintingStyle.stroke
        ..strokeWidth = 18,
    );

    if (total <= 0) return;

    var start = -math.pi / 2;
    const gap = 0.06;
    final nonZero = segments.where((s) => s.value > 0).length;

    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      if (seg.value <= 0) continue;
      final sweep = (seg.value / total) * math.pi * 2;
      final drawSweep = nonZero > 1 ? math.max(0.04, sweep - gap) : sweep;
      final isDimmed = focused != null && focused != i;
      final isHot = focused == i;
      final paint = Paint()
        ..color = seg.color.withValues(alpha: isDimmed ? 0.3 : 1)
        ..style = PaintingStyle.stroke
        ..strokeWidth = isHot ? 21 : 18
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(
        rect,
        start + (nonZero > 1 ? gap / 2 : 0),
        drawSweep,
        false,
        paint,
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) =>
      old.total != total || old.focused != focused;
}

