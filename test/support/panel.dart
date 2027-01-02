import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/admin_parts.dart';

/// El panel recién abierto, como lo arma la pantalla.
Future<AdminData> loadAdminData({String? selectedCompanyId}) async {
  final panel = AdminPanel(companyId: selectedCompanyId, painted: () {});
  await panel.refreshAll();
  final d = panel.data;
  panel.dispose();
  return d ?? (throw StateError('El panel no se armó'));
}
