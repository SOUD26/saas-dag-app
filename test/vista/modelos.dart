/// Un modelo 3D inventado, con una pieza de cada clase (docs/disenos/vista-sitios-modelados.md). Copia nueva en cada llamada.
Map<String, dynamic> modeloInventado({bool muestra = true}) => {
      'version': 1,
      'origen': {'x': 0, 'z': 0, 'giro': .2},
      'centro': [0, 0],
      'vista': {
        'escala': .5,
        'persona': 2,
        'giro': [.3, .5],
        'limites': [-90, 90, -60, 60],
        'cabe': [60, 40],
      },
      'suelo': [
        {'borde': [[-50, -30], [50, -30], [50, 30], [-50, 30]], 'material': 'lote'},
      ],
      'calles': [
        [6, [[-40, 0], [40, 0]]],
      ],
      'casas': [[-20, -15, 12, 9, 0]],
      'naves': [
        {'x': 20, 'z': -15, 'ancho': 20, 'largo': 14, 'hombro': 6, 'punta': 8, 'claros': [[1, 0]]},
      ],
      'muros': [
        {'camino': [[-48, 28], [48, 28]], 'alto': 2.5, 'grueso': .3, 'material': 'muro'},
      ],
      'marcas': [
        {'tipo': 'ambas', 'nombre': 'Portón', 'x': 40, 'z': 5, 'mira': -1.57, 've': ['Cámara patio']},
        {'tipo': 'camara', 'nombre': 'Cámara patio', 'x': 0, 'z': 10, 'mira': 1.57, 've': ['Garita', 'Portón'], 'alcance': 30},
      ],
      'puestos': {'Garita': [35, 8], 'Ronda': [-20, 5]},
      'recorridos': {
        'Ronda': {
          'puntos': [['Fondo', -40, 0], ['Frente', 40, 0]],
          'camino': [[-40, 0], [40, 0]],
        },
      },
      'medidas': {
        'datos': [['Alto', '8 m en la punta']],
        'nota': 'Medidas inventadas.',
      },
      if (muestra)
        'muestra': {
          'supervisor': 'Rosa',
          'ingresos': '12 visitas, 3 adentro',
          'puestos': {
            'Garita': {'color': '#a0714f', 'tez': '#a56a45', 'documentos': 'Al día'},
            'Ronda': {
              'color': '#d6409f',
              'tez': '#7a4a2c',
              'documentos': 'Al día',
              'faltas': 1,
              'aviso': {
                'corto': 'Fuera del puesto, 7 min',
                'titulo': 'Fuera del puesto',
                'detalle': 'Está a 60 m de su puesto.',
                'falta': 'Falta que alguien diga que va o que lo llame.',
                'donde': 'A 60 m de su puesto',
                'minutos': 7,
                'en': [30, 0],
              },
            },
          },
        },
    };
