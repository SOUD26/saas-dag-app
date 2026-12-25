import 'package:flutter/widgets.dart';

/// Fuera de la web no hay mapa (la vista solo se publica en web; esto existe para las pruebas).
class MapaPlataforma extends StatelessWidget {
  const MapaPlataforma(
      {super.key, required this.datos, required this.alTocar, required this.alGuarda, required this.alCompleto, required this.alFallar});
  final String datos;
  final void Function(String id) alTocar;
  final void Function(String id) alGuarda;
  final void Function(bool completo) alCompleto;
  final VoidCallback alFallar;

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
