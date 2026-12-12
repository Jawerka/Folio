import 'package:flutter/material.dart';
import 'package:leap_sliver_list/leap_sliver_list.dart';

/// Measure offscreen messages within the list's per-frame layout budget.
class HistoryPrecalculation extends ExtentPrecalculationPolicy {
  @override
  bool shouldPrecalculateExtents(ExtentPrecalculationContext context) => true;
}

class HistoryScrollbar extends StatefulWidget {
  const HistoryScrollbar({
    super.key,
    required this.scroll,
    required this.items,
    required this.appearance,
    required this.rowVersions,
    required this.child,
  });
  final ScrollController scroll;
  final ListController items;
  final Object appearance;
  final List<Object> rowVersions;
  final Widget child;

  @override
  State<HistoryScrollbar> createState() => _HistoryScrollbarState();
}

class _HistoryScrollbarState extends State<HistoryScrollbar> {
  bool ready = false, pending = false;

  @override
  void initState() {
    super.initState();
    widget.items.addListener(checkMeasurements);
  }

  @override
  void didUpdateWidget(HistoryScrollbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final items = widget.items;
    if (!items.isAttached) return;
    if (widget.appearance != oldWidget.appearance) {
      items.invalidateAllExtents();
      ready = false;
      return;
    }
    // Earlier posts can be edited, including from the project gallery.
    for (
      var i = 0;
      i < oldWidget.rowVersions.length &&
          i < widget.rowVersions.length &&
          i < items.numberOfItems;
      i++
    ) {
      if (oldWidget.rowVersions[i] != widget.rowVersions[i]) {
        items.invalidateExtent(i);
      }
    }
  }

  void checkMeasurements() {
    if (pending) return;
    pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      pending = false;
      if (!mounted || !widget.items.isAttached) return;
      final measured = widget.items.numberOfItemsWithEstimatedExtent == 0;
      if (ready != measured) setState(() => ready = measured);
    });
  }

  @override
  void dispose() {
    widget.items.removeListener(checkMeasurements);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawScrollbar(
    controller: widget.scroll,
    thumbVisibility: ready,
    interactive: ready,
    thumbColor: ready
        ? Theme.of(context).colorScheme.onSurface.withValues(alpha: .42)
        : Colors.transparent,
    thickness: 8,
    radius: const Radius.circular(5),
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: widget.child,
    ),
  );
}
