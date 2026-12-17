import 'package:kitchen_hero_app/src/catering/kitchen_catering_queue_view.dart';
import 'package:kitchen_hero_app/src/catering/packaging_board_view.dart';
import 'package:kitchen_hero_app/src/checklists/checklists_board_view.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Two-tab `Kitchen` workspace (**Checklists** default, **Catering Queue**)
/// inside `AdaptiveShell`.
class KitchenWorkspace extends StatelessWidget {
  const KitchenWorkspace({
    required this.transport,
    required this.accessToken,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;

  @override
  Widget build(BuildContext context) {
    return _OperationalTabbedWorkspace(
      title: 'Kitchen Workspace',
      tabs: const <Widget>[
        Tab(
          key: Key('kitchen_tab_checklists'),
          height: 56,
          text: 'Checklists',
        ),
        Tab(
          key: Key('kitchen_tab_catering_queue'),
          height: 56,
          text: 'Catering Queue',
        ),
      ],
      views: <Widget>[
        ChecklistsBoardView(
          key: const ValueKey<String>('kitchen_checklists_board'),
          transport: transport,
          authToken: accessToken,
          headerTitle: 'Kitchen Checklists',
          sectionFilterRole: StaffRole.cook,
        ),
        KitchenCateringQueueView(
          transport: transport,
          authToken: accessToken,
        ),
      ],
    );
  }
}

/// Two-tab `Packaging` workspace (**Packaging** default, **Checklists**)
/// inside `AdaptiveShell`.
class PackagingWorkspace extends StatelessWidget {
  const PackagingWorkspace({
    required this.transport,
    required this.accessToken,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;

  @override
  Widget build(BuildContext context) {
    return _OperationalTabbedWorkspace(
      title: 'Packaging Workspace',
      tabs: const <Widget>[
        Tab(
          key: Key('packaging_tab_packaging'),
          height: 56,
          text: 'Packaging',
        ),
        Tab(
          key: Key('packaging_tab_checklists'),
          height: 56,
          text: 'Checklists',
        ),
      ],
      views: <Widget>[
        PackagingBoardView(
          transport: transport,
          authToken: accessToken,
        ),
        ChecklistsBoardView(
          key: const ValueKey<String>('packaging_checklists_board'),
          transport: transport,
          authToken: accessToken,
          headerTitle: 'Packaging Checklists',
          sectionFilterRole: StaffRole.packager,
        ),
      ],
    );
  }
}

class _OperationalTabbedWorkspace extends StatelessWidget {
  const _OperationalTabbedWorkspace({
    required this.title,
    required this.tabs,
    required this.views,
  });

  final String title;
  final List<Widget> tabs;
  final List<Widget> views;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DefaultTabController(
      length: tabs.length,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Material(
            color: theme.colorScheme.surface,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
                  child: Text(
                    title,
                    style: theme.textTheme.headlineSmall,
                  ),
                ),
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: tabs,
                ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(children: views),
          ),
        ],
      ),
    );
  }
}
