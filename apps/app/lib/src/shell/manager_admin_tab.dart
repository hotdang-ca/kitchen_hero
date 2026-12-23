import 'package:material_ui/material_ui.dart';

/// Ordered sub-tabs inside the `Manager/Admin` adaptive workspace.
enum ManagerAdminTab {
  dashboard('Dashboard'),
  orders('Orders'),
  catalog('Catalog'),
  checklists('Checklists'),
  templates('Templates'),
  staff('Staff'),
  stations('Stations'),
  trips('Trips'),
  fleet('Fleet'),
  history('History');

  const ManagerAdminTab(this.label);

  final String label;

  /// Canonical widget key used for the tab in `ManagerAdminWorkspace`.
  Key get tabKey => Key('manager_admin_tab_$name');
}
