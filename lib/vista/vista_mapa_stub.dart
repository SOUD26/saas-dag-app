import 'package:flutter/widgets.dart';

/// Fuera de la web no hay mapa (la vista solo se publica en web; esto existe para las pruebas).
class MapaPlataforma extends StatelessWidget {
  const MapaPlataforma({super.key, required this.modelos, required this.datos, required this.avisar, required this.alFallar});
  final Map<String, String> modelos;
  final String datos;

  /// Qué se tocó y su valor (`avisar`, en `vista_web/mapa.js`).
  final void Function(String que, Object? valor) avisar;
  final VoidCallback alFallar;

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
