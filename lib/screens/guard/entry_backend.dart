import '../../notebook/notebook.dart';
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';

import 'guard_store.dart';

/// Lo que la pantalla de ingreso necesita de quien la usa: el guarda (turno en el teléfono)
/// o la garita (portero en una computadora o tablet del sitio). Una sola pantalla, dos dueños.
abstract class EntryBackend {
  /// Datos del sitio: site_mode, vehicle_doc_rule, units.
  Map<String, dynamic>? get site;

  /// Empresas que visitan (lista para elegir en bodegas y oficinas).
  List<Map<String, dynamic>> get visitorCompanies;

  /// El botón de pánico solo existe para el guarda.
  bool get showPanic;

  /// Si la placa ya vino a este sitio: nombre, documento (últimos 4), casa, visitas. null si no o sin señal.
  Future<Map<String, dynamic>?> recognizePlate(String plate);

  /// Pases vigentes hoy que dieron los condóminos (visitas anunciadas, frecuentes, trabajadores, obra).
  /// Lista vacía si no hay señal.
  Future<List<Map<String, dynamic>>> passesNow();

  /// Toma la foto. [purpose] es 'plate' o 'doc'. null si se canceló o no hay cámara.
  Future<XFile?> capture(BuildContext context, String purpose, {int quality = 85, double maxWidth = 1600});

  /// Guarda el ingreso con su foto en el cuaderno y dice cómo quedó. Lanza `NotSaved` si el teléfono está lleno.
  Future<SavedEntry> saveEntry({
    required String id,
    required DateTime at,
    required Map<String, dynamic> data,
    required InsideEntry inside,
    String? photoPath,
  });
}

typedef SavedEntry = ({Note note, NoteState state, Notebook book});
