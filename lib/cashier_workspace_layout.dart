import 'package:flutter/material.dart';

/// Compact, responsive two-pane cashier workspace.
///
/// The incoming widgets are ordered as catalogue, divider, then ticket. A
/// desktop keeps the ticket on the left and tap-to-add catalogue on the right;
/// touch devices switch between those panes without producing one very long
/// mixed page.
class CashierWorkspaceLayout extends StatefulWidget {
  const CashierWorkspaceLayout({
    super.key,
    required this.children,
    this.initialIndex = 0,
  });
  final List<Widget> children;
  final int initialIndex;

  @override
  State<CashierWorkspaceLayout> createState() => CashierWorkspaceLayoutState();

  static const navy = Color(0xff071a36);
  static const blue = Color(0xff174b83);
  static const silver = Color(0xffd7dee8);
  static const gold = Color(0xffd4af37);
}

class CashierWorkspaceLayoutState extends State<CashierWorkspaceLayout>
    with SingleTickerProviderStateMixin {
  static const navy = CashierWorkspaceLayout.navy;
  static const blue = CashierWorkspaceLayout.blue;
  static const silver = CashierWorkspaceLayout.silver;
  static const gold = CashierWorkspaceLayout.gold;
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 2,
      initialIndex: widget.initialIndex.clamp(0, 1).toInt(),
      vsync: this,
    );
  }

  /// Moves the compact cashier workspace to its ticket pane before a parent
  /// action tries to reveal controls that are lazily built in that pane.
  Future<void> showTicket() async {
    if (_tabs.index != 1) {
      _tabs.animateTo(1, duration: const Duration(milliseconds: 180));
      // Do not return after the first frame: TabBarView keeps the destination
      // pane lazy until its transition advances, so anchors inside it may not
      // exist yet. Wait for the controller to finish (with a bounded fallback)
      // before the caller looks up the checkout panel.
      final deadline = DateTime.now().add(const Duration(milliseconds: 450));
      while (mounted &&
          (_tabs.indexIsChanging || _tabs.index != 1) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
    }
    if (mounted) await WidgetsBinding.instance.endOfFrame;
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final children = widget.children;
      final split = children.indexWhere(
        (w) => w.key == const ValueKey('pos_draft_divider'),
      );
      if (split < 0) {
        return ListView(padding: const EdgeInsets.all(12), children: children);
      }
      final catalog = children.take(split).toList();
      final ticket = children.skip(split + 1).toList();
      if (size.maxWidth < 900) {
        return Column(
          children: [
            Container(
              color: Colors.white,
              child: TabBar(
                controller: _tabs,
                indicatorColor: gold,
                indicatorWeight: 3,
                labelColor: navy,
                unselectedLabelColor: const Color(0xff64748b),
                labelStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
                tabs: [
                  Tab(
                    icon: const Icon(Icons.grid_view_rounded, size: 18),
                    text: Localizations.localeOf(context).languageCode == 'ar'
                        ? 'الخدمات والمنتجات'
                        : 'Catalog',
                  ),
                  Tab(
                    icon: const Icon(Icons.receipt_long_outlined, size: 18),
                    text: Localizations.localeOf(context).languageCode == 'ar'
                        ? 'الطلب الحالي'
                        : 'Current order',
                  ),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _pane(
                    context,
                    title: Localizations.localeOf(context).languageCode == 'ar'
                        ? 'الكتالوج'
                        : 'Catalog',
                    icon: Icons.grid_view_rounded,
                    children: catalog,
                  ),
                  _pane(
                    context,
                    title: Localizations.localeOf(context).languageCode == 'ar'
                        ? 'الطلب الحالي'
                        : 'Current order',
                    icon: Icons.receipt_long_outlined,
                    children: ticket,
                  ),
                ],
              ),
            ),
          ],
        );
      }

      final direction = Directionality.of(context);
      return Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 4,
                child: Directionality(
                  textDirection: direction,
                  child: _pane(
                    context,
                    title: Localizations.localeOf(context).languageCode == 'ar'
                        ? 'الطلب الحالي'
                        : 'Current order',
                    icon: Icons.receipt_long_outlined,
                    children: ticket,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 6,
                child: Directionality(
                  textDirection: direction,
                  child: _pane(
                    context,
                    title: Localizations.localeOf(context).languageCode == 'ar'
                        ? 'الخدمات والمنتجات'
                        : 'Services & products',
                    icon: Icons.grid_view_rounded,
                    children: catalog,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _pane(
    BuildContext context, {
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    const actionBarKey = ValueKey('cashier_ticket_action_bar');
    final pinnedActions = children
        .where((child) => child.key == actionBarKey)
        .toList();
    final scrollingChildren = children
        .where((child) => child.key != actionBarKey)
        .toList();

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xfff8fafc),
        border: Border.all(color: silver),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Color(0x10071a36),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            height: 46,
            padding: const EdgeInsetsDirectional.only(start: 12, end: 10),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: silver)),
            ),
            child: Row(
              children: [
                Icon(icon, size: 18, color: blue),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: navy,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Container(
                  width: 24,
                  height: 3,
                  decoration: BoxDecoration(
                    color: gold,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Column(
              children: [
                for (final actionBar in pinnedActions)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: actionBar,
                  ),
                Expanded(
                  child: ListView(
                    key: ValueKey('pos_pane_${title.hashCode}'),
                    padding: const EdgeInsets.all(8),
                    children: scrollingChildren,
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
