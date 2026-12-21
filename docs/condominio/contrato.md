# Contrato del módulo Condominios — v1.0 (borrador, 20 dic 2026)

Decisiones tomadas por Isaac en la entrevista del 18 y 20 de diciembre (hilo "Escribir contrato del modo condominio").
Base: código de `app-login`, auditoría 4 (`/mnt/project-files/auditoria-2026-12-20/4-condominios.md`) e investigación de mercado (`/mnt/project-files/analisis-competencia/mejores-apps-condominio-2026-12.md`).

**Este documento no autoriza a programar.** Condominios se construye después de cerrar las fases 1 y 2 del plan de arreglos (`/mnt/project-files/auditoria-2026-12-20/PLAN-ARREGLOS.md`). Cero funciones nuevas antes.

Marcas usadas: **[YA EXISTE]** se reutiliza lo que hay, **[CORREGIR]** existe pero está mal según la auditoría, **[NUEVO]** no existe, **[FASE POSTERIOR]** no va en la primera versión: solo se le deja el lugar.

---

## 0. La idea en 5 líneas
1. Condominios es **un producto propio**: se vende solo, a un condominio que no tiene empresa de seguridad.
2. Una **empresa de seguridad** puede comprarlo para ofrecerlo a sus clientes, o **vincular** su cuenta con la de un condominio.
3. Son **dos cuentas separadas con un "enchufe"** entre ellas. Sin enchufe, cada una funciona completa por su lado. El enchufe se quita y cada uno conserva lo suyo.
4. Lo que nos separa del mercado: **la app del condominio que trae la seguridad adentro** (pánico con respuesta real, portería con persona identificada, salida de cada visita controlada).
5. Todo se configura **por condominio**, con plantillas de arranque, y todo es **simple**: el residente autoriza en 3 toques, el portero registra en 2 pasos.

---

## 1. Cómo funciona HOY (según el código y la auditoría)
- Hay tablas y pantallas de condóminos, casas, pases, avisos, permisos de obra, garita con porteros y jornadas, y portal del cliente. Base buena de tablas y permisos **[YA EXISTE]**.
- Uso real casi nulo: 1 condómino, 0 avisos, 0 porteros, 0 garitas, 0 ingresos con pase. El flujo "anuncio la visita → llega → me avisan → sale" **nunca se ha visto completo**.
- Hoy el condominio es siempre **cliente de una empresa de seguridad** (no puede existir solo). Hay un selector `companies.kind` a medias que nadie usa (CO-19).
- Fallas que este contrato corrige (detalle en la auditoría):
  - Condominios escribe directo en las alertas, la bitácora y los ingresos de Seguridad (CO-02).
  - La garita usa la cola sin señal y la pantalla del guarda, que también lleva el pánico (CO-13).
  - Los avisos no llegan al teléfono del condómino, y el contador dice "enviado a N" contando encolados (CO-05).
  - 14 funciones del módulo responden aunque el módulo esté apagado; una perdió el chequeo por reemplazo de texto (CO-03, CO-04).
  - La garita registra ingresos con una jornada cerrada (CO-06).
  - En `lib/screens/condo/` están mezclados Condominios y el portal del cliente de Seguridad (CO-14).
  - No hay pruebas de aislamiento del módulo (CO-08).
- Candado de CI: `candado-condominio` ya es chequeo obligatorio (Isaac, 20 dic). **[CORREGIR]** todavía decide por el nombre de la rama (`condo/*`) y no reconoce `lib/screens/condo` ni `lib/screens/gate` como propios (CO-01).

---

## 2. Reglas que el módulo debe cumplir (no se negocian en cada PR)

### 2.1 Frontera con Seguridad (CLAUDE.md, "Módulos separados")
- Código nuevo en `lib/condominio/`; tablas y funciones nuevas con prefijo `condo_`; migraciones `<fecha>_condo_<tema>.sql`. Las tablas viejas no se renombran.
- Un PR de Condominios no toca archivos ni funciones de Seguridad. Lo compartido (login, empresas, roles, sitios, módulos, `permissions`, `audit_log`) solo cambia con contrato y PR aparte.
- **Condominios habla con Seguridad solo por el enchufe** (sección 4). Nunca escribe en alertas, turnos, bitácora ni cola del guarda.
- Apagar el módulo no cambia ni una pantalla de Seguridad.

### 2.2 Escalabilidad (Isaac, 20 dic), aterrizada en 5 reglas revisables
1. **Cada función es una pieza que se enciende por condominio** (visitas, paquetes, avisos, reportes, cuotas, alerta vecinal, pánico). Apagar una no rompe las otras. Cada función empieza con su chequeo de módulo, escrito completo en su migración (nunca por reemplazo de texto).
2. **La conexión con Seguridad pasa solo por el enchufe.**
3. **Nada fijo en el código:** nombres de niveles, documentos que se piden, tiempos, plazos de borrado y quién responde se configuran por condominio y por país.
4. **Todo dato tiene dueño: el condominio.** Si cambia de empresa de seguridad o se queda solo, conserva residentes, casas e historial.
5. **Lo de fases posteriores no se construye ahora, solo se le deja el lugar.** Ejemplo: "portero" es un puesto que puede estar en la entrada o a distancia; la casa tiene un libro de cuenta aunque hoy no se cobre en línea.

### 2.3 Simple (Isaac, 20 dic)
- El residente autoriza una visita en **3 toques máximo** (nombre, cuándo, listo).
- El portero registra un ingreso en **2 pasos** (leer documento con la cámara, confirmar). El sistema pone la casa, la autorización y la hora de salida.
- Si una pantalla necesita más, se rediseña antes de construirla.
- **Plantillas de arranque** al crear el condominio ("Simple" o "Completo"): dejan todos los interruptores configurados de una vez. Después se ajusta lo necesario.

### 2.4 Reglas que vienen de Seguridad y aplican igual
- Permisos en SQL (RLS y funciones), con prueba de aislamiento por tabla.
- Quitar acceso = `active=false`, nunca borrar. Cambios sensibles a `audit_log`.
- Ningún botón muerto. "Hecho" = visto en pantalla.
- Los errores no se tragan (`exception when others then null` prohibido; corrige CO-16).

---

## 3. Cuentas, roles y estructura

### 3.1 Cómo entra un condominio al sistema (P1)
| Caso | Cómo queda | Marca |
|---|---|---|
| Condominio solo, sin seguridad | Cuenta propia de condominio. Isaac le activa piezas desde su panel | [NUEVO] |
| Empresa de seguridad que lo ofrece a su cliente | La empresa crea o paga la cuenta del condominio; el condominio sigue siendo dueño de sus datos | [NUEVO] |
| Empresa de seguridad vinculada | Dos cuentas con enchufe (sección 4). Se desenchufa sin perder nada | [NUEVO] |
| Condominio cliente de Seguridad (como hoy) | Se migra al modelo de cuenta propia + enchufe | [CORREGIR] |

Quién paga la suscripción: el condominio o la empresa de seguridad. El cobro por residente queda **[FASE POSTERIOR]** (pagos individuales, morosos, cortes). El modelo deja el lugar para los tres pagadores.

Decisión técnica a confirmar en el primer PR: la cuenta de condominio se guarda como una fila de `companies` con su tipo (reaprovecha el `companies.kind` a medias, CO-19) o como tabla propia `condo_accounts`. Recomendación: **fila de `companies` con tipo**, porque roles, módulos y permisos ya cuelgan de la empresa. Es un cambio compartido: va en PR aparte con pruebas de Seguridad en verde.

### 3.2 Roles del condominio
| Rol | Qué hace | Marca |
|---|---|---|
| **Dirección** | Nivel de arriba. Puede ser junta de vecinos o los dueños del residencial (Xelagardens: dueños, sin junta). Aprueba lo delicado. Si tiene varios residenciales, los ve todos juntos | [NUEVO] |
| **Administrador** | Día a día: residentes, casas, portería, avisos, reportes, cuotas. Subordinado a la Dirección | [YA EXISTE a medias: hoy es el `client`] |
| **Portero** | Persona en la entrada con sesión iniciada | [YA EXISTE a medias: `gatekeepers`] |
| **Residente titular** | Invita a los de su casa y decide qué puede hacer cada uno | [YA EXISTE a medias: `resident` + `unit_members`] |
| **Residente** | Dueño o inquilino. Autoriza visitas según lo que le permita el titular | [CORREGIR] |
| **Personal de la casa** | No es cuenta: es una autorización fija con días y horas (empleada, jardinero, niñera) | [NUEVO] |

Aprobación de la Dirección (P administración = D): cada condominio elige qué necesita aprobación. Lista de arranque corta: cambiar las reglas de la portería, dar de baja a un residente, vincular o desvincular una empresa de seguridad. Un condominio chico sin administrador deja todo en manos de la Dirección.

Dueño e inquilino: el dueño que alquila conserva avisos de la Dirección (y votos, en fase posterior); el inquilino maneja visitas y paquetes. Cuando el inquilino se va, se le quita el acceso sin tocar al dueño.

Límite de hoy a corregir: una persona solo puede ser condómino en un condominio (CO-21). La nueva estructura debe permitir que una persona tenga casas en más de un condominio. **[CORREGIR]**

### 3.3 Alta de residentes (D)
- La administración invita por enlace (WhatsApp o correo) **[YA EXISTE]**, o el residente se registra con un **código del condominio** **[NUEVO]**.
- En los dos casos, la administración **confirma la casa y si es dueño o inquilino** antes de que el residente pueda usar algo. El residente no elige casa solo.
- Corregir de paso: el código de invitación viaja en la dirección web y el correo se da por confirmado (CO-09); una cuenta de garita puede canjear una invitación (CO-11).

### 3.4 Estructura del condominio [NUEVO]
- Cada condominio arma su árbol con los nombres que usa: Fase/Casa, Torre/Piso/Apartamento, Etapa/Sección/Lote. Cantidad de niveles libre.
- Lo usan: avisos dirigidos, búsqueda del portero, reportes, alerta vecinal (avisar primero a la misma torre o fase), cuotas y la vista multi-residencial de la Dirección.
- Reutiliza y amplía `site_areas` / `site_units` de hoy **[YA EXISTE a medias]**.
- Las zonas de rondas de Seguridad son otra cosa y se quedan en Seguridad. Se pueden relacionar por el enchufe; ninguna depende de la otra.

---

## 4. El enchufe con Seguridad [NUEVO]
Es la única puerta entre los dos módulos. Se activa cuando una empresa de seguridad se vincula con un condominio.

| Qué cruza | Dirección | Cómo |
|---|---|---|
| Pánico con respuesta garantizada | Condominio → Seguridad | Función-puente de Seguridad "abrir pánico del residente". Entra a la escalera que ya existe |
| Aviso "visita no salió" sin respuesta del residente | Condominio → Seguridad | Función-puente "avisar al guarda del puesto". Sigue la escalera de Seguridad |
| Reporte del residente que es de seguridad | Condominio → Seguridad | La misma función-puente |
| Quién está de turno en la entrada, rondas de hoy | Seguridad → Condominio | Función de lectura con columnas elegidas (corrige CO-12) |
| Incidentes visibles | Seguridad → Condominio | Solo los que la empresa marque visibles |
| Guarda como portero | Seguridad → Condominio | El guarda de la empresa opera la portería con su turno, latido y supervisor |

Reglas del enchufe:
- Seguridad expone funciones con nombre claro; Condominios solo llama a esas. Nunca lee tablas internas de alertas o turnos.
- Las alertas propias de Condominios (visita que no salió, obra, toque de queda de trabajadores) **no entran a la escalera de Seguridad salvo por el enchufe**. Sin enchufe, van a una bandeja propia del condominio. Hoy van directo (CO-02, CO-22). **[CORREGIR]**
- Desenchufar: cada uno conserva su historial; las funciones-puente dejan de responder para ese condominio.
- Agregar una función-puente nueva es un **cambio de Seguridad**: lleva su propio PR con contrato y las pruebas de Seguridad en verde.

---

## 5. Pánico del residente (P2 = E)
Dos niveles con nombres distintos. Nunca se promete una respuesta que no se puede garantizar.

### 5.1 "Alerta vecinal" (condominio sin empresa de seguridad) [NUEVO]
1. Le suena a la portería y a la administración.
2. Si nadie responde en 2 minutos, les suena a la Dirección y a los contactos de emergencia del residente.
3. La pantalla del residente muestra el botón para llamar al número de emergencias del país, con la dirección lista para dictar.
4. Cada condominio puede avisar primero a los vecinos de la misma fase o torre (usa la estructura 3.4).
5. La activa Isaac desde su panel (pieza de pago).

### 5.2 "Pánico con respuesta garantizada" (empresa de seguridad vinculada) [YA EXISTE la escalera; NUEVO el puente]
- Solo existe si alguien puede llegar al condominio: **guarda fijo** en el sitio o **respuesta móvil** (guarda o supervisor en moto).
- Usa la escalera de pánico de Seguridad tal cual (supervisor, monitoreo, admin, "Voy en camino", "Llegué" con ubicación, cierre con qué pasó).
- **No se construye antes de que Seguridad cierre las fases 1 y 2 del plan de arreglos** (el aviso debe llegar de verdad y el pánico debe tener su camino propio).

### 5.3 Central subcontratada [FASE POSTERIOR]
- Isaac corrigió: una central que solo llama no sirve y no se vende.
- Una central solo califica si trae unidad de respuesta en sitio. Se modela como una empresa de seguridad (solo monitoreo + unidad móvil) vinculada a muchos condominios con el mismo enchufe.
- Requiere antes que el monitoreo en web reciba avisos confiables (auditoría, plan de arreglos F1).

### 5.4 Pendiente de decidir
- Freno contra falsas alarmas del residente (mantener presionado, cancelar en 5 s, reporte mensual a la Dirección). Recomendación previa: mantener presionado 3 s + 5 s para cancelar + reporte mensual.

---

## 6. Portería y visitas (corazón del módulo)

### 6.1 Reglas de la portería (P3)
- **Sin QR.**
- **Siempre hay al menos una persona en la entrada con sesión iniciada** (guarda o portero). Se sabe que hay alguien y quién. Se descarta el modo sin portero.
- Registro de entrada y salida **leyendo el documento o la placa con la cámara**, igual que en Seguridad **[YA EXISTE la lectura en Seguridad: reutilizar sin copiar]**.
- Equipos: teléfono, tableta o computadora de la garita. Primera versión: la app web con cámara USB **[YA EXISTE `webcam_web.dart`]**. Programa `.exe` que lee las cámaras fijas del lugar y detecta la placa al acercarse: **[FASE POSTERIOR]**, porque falta medir la lectura de placas de noche.
- **Portería simple** (portero del condominio): marca inicio y fin de su jornada, y la administración ve si la garita está atendida. Sin alarmas ni escalera. La garita **no registra con jornada cerrada** (corrige CO-06).
- **Portería con guarda** (empresa vinculada): el guarda trabaja con todo lo de Seguridad (turno, latido, relevo, supervisor).
- La portería de Condominios **tiene su propia cola sin señal**. No usa la cola del guarda, que lleva el pánico (corrige CO-13). Si se quiere una sola pieza de cola, se extrae a lo compartido en PR aparte con contrato.

### 6.2 Cómo autoriza el residente
- Forma principal: **nombre + casa** (como Xelagardens hoy, por teléfono a la garita). Nadie se sabe placas ni DPI.
- También puede autorizar por placa o por documento si los tiene.
- **Cruce al llegar:** la visita dice a qué casa va, el portero lee el documento, el sistema compara el nombre leído con los autorizados de esa casa y muestra "Autorizado por casa 12".
- Después de la primera visita, el sistema **recuerda documento y placa** de esa persona para esa casa; el residente puede marcarla como **visita frecuente**.
- Personal de la casa: autorización fija con días y horas; el portero ve si llega fuera de su día.
- Regla a revisar del sistema de hoy: un pase solo vale si la casa tiene una cuenta activa, sin avisar (CO-17). Con la nueva estructura: el pase se puede crear, y si la casa no tiene cuenta activa se avisa al crearlo. **[CORREGIR]**

### 6.3 Visita que nadie autorizó (D, con cambio de Isaac)
1. El portero toca "Preguntar a la casa".
2. Le suena al residente con nombre y foto de la visita. Responde Sí o No.
3. A los demás adultos de la casa **solo les suena si cada uno lo activó en su cuenta** (apagado por defecto).
4. Si nadie responde, el portero aplica la regla del condominio: no entra, o entra dejando documento.
5. Queda registrado quién autorizó cada ingreso.

### 6.4 Repartos
- Principio: **nadie entra si la casa no lo espera o no lo aprueba en ese momento.** No existe "que pase siempre".
- Toque "Espero un reparto": un toque, vale 2 horas. El portero ve "Casa 12 espera reparto".
- Reparto que nadie espera: "Preguntar a la casa".
- El repartidor se registra con documento y placa como cualquier visita.

### 6.5 Hora de salida (D)
- Toda visita tiene una hora límite según su tipo. Tiempos de arranque: **reparto 20 min, servicio la hora que dio el residente, visita social hasta medianoche**. Cada condominio los ajusta.
- El residente puede marcar "se queda a dormir".
- 15 minutos antes, aviso solo al residente: "El jardinero sale a las 2:00".
- Si a la hora no hay salida registrada, le suena al residente que autorizó: "Sigue adentro. ¿Le das más tiempo?".
- Si dice que no o no responde: aviso al portero o guarda (y a la Dirección si el condominio lo configura) para hacer un **recorrido**. Con empresa vinculada, va por el enchufe a la escalera de Seguridad.
- El recorrido se cierra con resultado: "seguía trabajando", "no se encontró" o "ya había salido y no se registró".
- **"Ya había salido y no se registró" cuenta como falta del portero o guarda**, por persona y por mes, en el reporte de cumplimiento.
- Reutiliza la base de "overstay" que existe hoy **[YA EXISTE a medias; CORREGIR: hoy crea alertas en Seguridad directo y traga errores]**.

### 6.6 Salida
- **No se abre barrera ni portón sin registrar la salida** (escaneo del documento o la cámara leyendo la placa).
- Advertencia: mientras la app no controle la barrera, es regla de trabajo y no bloqueo físico. Lo hace cumplir el reporte de faltas. El control de barrera es **[FASE POSTERIOR]**.
- Visitante a pie: se vuelve a leer el documento. Respaldo: la lista **"Adentro ahora"** con foto de cada visita abierta; el portero toca a la persona. Nunca salida "de memoria".
- La lista "Adentro ahora" la ven también la administración y el guarda: cuánta gente ajena hay dentro y desde qué hora **[YA EXISTE a medias: `gate_inside`]**.

### 6.7 Documento retenido en garita
- Interruptor del condominio, **apagado por defecto** (foto + documento leído + autorización bastan). Revisar con abogado si retener un documento de identidad es legal en cada país.
- Si está encendido (Xelagardens): al entrar, el sistema asigna un **número de casillero**. Al salir, la cámara lee la placa y muestra "Juan Pérez, casillero 7". **Registrar la salida da por devuelto el documento**, sin botón extra. A pie: buscar por nombre o casa.
- En el cambio de turno, el que recibe ve los casilleros ocupados y de quién.

### 6.8 Paquetes (D, solo condominios que reciben en garita)
- Interruptor "¿La garita recibe paquetes?" (Xelagardens: no).
- Foto del paquete al recibirlo, aviso al residente, retiro con **código de 4 números** que solo ve el residente.
- Recordatorio a las 48 horas sin retirar.
- Los paquetes pendientes aparecen en la lista del cambio de turno (misma pieza que los casilleros).

### 6.9 Pantalla "Reglas de la portería" [NUEVO]
Interruptores por condominio: recibe paquetes, repartos, retener documento (todos / repartos y servicios), qué documento se exige (DPI, licencia), tiempos de salida por tipo, a quién va el recorrido, regla para visita sin respuesta. **Cada casa puede ser más estricta que su condominio, nunca menos.**

---

## 7. Datos de las visitas (E, con decisión de Isaac)
- Cada condominio elige el plazo, con máximo 1 año. Arranque: **90 días**.
- Al vencer se borran la foto y la imagen del documento. Queda el registro mínimo: fecha, hora, casa, placa, y el número del documento.
- El número del documento se guarda de dos formas:
  - **Huella cifrada** para el día a día: reconoce a la misma persona y permite buscar todas sus visitas. En pantalla solo se ven los últimos 4 dígitos (regla que ya existe en Seguridad).
  - **Copia cifrada del número completo**, que solo se abre con **"apertura justificada"**: motivo escrito, registro en `audit_log` que nunca se borra. Pueden pedirla la Dirección de ese condominio e Isaac (orden legal o pedido del cliente). No se avisa a la Dirección en cada apertura (decisión de Isaac).
- Recomendación: el contrato comercial con el cliente dice que las aperturas quedan registradas.
- Registrar los datos nuevos en el documento `registro-datos-legal`. Revisar plazos y retención con abogado en GT y CR.

---

## 8. Avisos de la administración (C + dirigidos)
- Notificación normal, **sin sonido especial** (Isaac no quiere alarma para avisos).
- El administrador ve **quién lo leyó** por casa.
- Botón **"Compartir en WhatsApp"**: copia el aviso para pegarlo en el grupo que ya usan. No se compite con el grupo.
- **Avisos dirigidos** a todo el condominio o a cualquier nivel de la estructura (fase, torre, piso, casa).
- Antes que nada: el residente tiene que registrar su teléfono para recibir avisos, con una puerta liviana que solo pide permiso de notificaciones, y el contador debe decir cuántos teléfonos lo recibieron (corrige CO-05) **[CORREGIR]**. Esto depende de la regla "un teléfono = un usuario" del plan de arreglos (PR 1 de Seguridad).
- Reutiliza `site_notices`, `notice_reads`, `publish_notice` **[YA EXISTE]**, con chequeo de módulo completo **[CORREGIR CO-04]**.

---

## 9. Qué ve el residente de la seguridad (D con recomendación)
Solo con empresa vinculada o portero propio:
- Quién está de turno en la entrada: nombre, foto, desde qué hora.
- Rondas de hoy en resumen: "3 de 4 hechas, última a las 8:40 pm".
- Incidentes del condominio sin datos personales, **solo los que la administración o la empresa marquen visibles**. Nunca automáticos.
- Reutiliza la regla actual del cliente de Seguridad (solo ve lo marcado visible) y las pantallas `client_patrol.dart` / `client_novelties.dart`, que son de Seguridad: se exponen al condominio por el enchufe.

---

## 10. Reportes del residente (todo seleccionable por condominio)
Interruptores: reportes encendidos o apagados, con o sin estados (recibido, en proceso, resuelto), foto obligatoria al marcar "Resuelto", reabrir una vez, resumen mensual a la Dirección.
- La administración **no está obligada** a cumplir cada pedido: puede cerrar como **"No procede"** con motivo de una lista ("le corresponde al residente", "no es área común", "se programa para otra fecha", "otro") y nota, sin foto.
- El residente puede reabrir **una sola vez** con comentario.
- Sin plazos obligatorios ni marcas de "vencido".
- **Lo de seguridad** (ruido, sospechoso, portón abierto) **no se apaga**: va directo al portero o guarda de turno (con empresa vinculada, por el enchufe).
- Plantilla "Simple" (Xelagardens): reportes sin estados, solo lista.

---

## 11. Cuotas (C, escalable)
- Cada casa tiene desde el primer día un **libro de cuenta**: cargos (cuota, multa, reserva) y abonos.
- Primera versión: la administración sube lo que debe cada casa; el residente ve su estado de cuenta y **sube la foto del depósito o transferencia**; la administración la marca como recibida. La app no toca dinero.
- Cobro en línea: **[FASE POSTERIOR]**, pieza seleccionable por condominio que solo agrega otra forma de abono. El libro y las pantallas no cambian.
- Conectar con apps que ya cobran (Neivor, Vivook) si un cliente grande lo pide, en vez de construirlo.

---

## 12. Qué se reutiliza y qué es nuevo (resumen)
| Pieza | Estado |
|---|---|
| Tablas de casas, miembros, invitaciones, pases, avisos, porteros, jornadas | [YA EXISTE] con chequeo de módulo a corregir |
| Lectura de documento y placa con cámara, cámara USB en web | [YA EXISTE] en Seguridad: reutilizar como pieza compartida, sin copiar |
| Escalera de pánico, rondas, novedades visibles al cliente | [YA EXISTE] en Seguridad: solo por el enchufe |
| Cuenta propia de condominio, Dirección, enchufe, funciones-puente | [NUEVO] |
| Estructura con niveles libres | [NUEVO] sobre `site_areas`/`site_units` |
| Reglas de la portería, plantillas, casilleros, "Adentro ahora" con foto, faltas del portero | [NUEVO] |
| Alerta vecinal | [NUEVO] |
| Paquetes, reportes, libro de cuenta | [NUEVO] |
| Huella y apertura justificada del documento | [NUEVO] |
| Cola sin señal propia de la portería | [NUEVO] (separa de la del guarda) |

---

## 13. Riesgos de choque con Turnos y Alertas
1. **Pánico del residente en la escalera de Seguridad**: si entra antes de que Seguridad cierre "el aviso llega" y "pánico con camino propio", un pánico de residente puede tapar o retrasar el de un guarda. Se construye al final y con revisor.
2. **Alertas de Condominios en la bandeja de Seguridad**: hoy una roja de toque de queda de trabajadores o 169 alertas de permisos de obra de prueba ensucian la bandeja real (CO-02, CO-22). Corrección: bandeja propia; solo cruza por el enchufe lo que el condominio decide escalar.
3. **Guarda que también es portero**: el turno, el relevo y el latido son de Turnos. La portería no puede abrir ni cerrar turnos; solo lee "quién está de turno" por el enchufe.
4. **Cola sin señal compartida**: la garita usa hoy la cola del guarda (CO-13). Si falla un registro de garita, puede trabar el envío de un pánico. Corrección: cola propia o pieza compartida con contrato.
5. **Funciones modificadas por reemplazo de texto** (CO-03): una reescritura de Seguridad puede borrar el chequeo de módulo de Condominios sin avisar. Cada función con su definición completa y una prueba que lo verifique.
6. **Cambios compartidos** (cuenta de condominio en `companies`, roles nuevos `Dirección` y `portero`, permisos): cada uno en PR pequeño aparte, con simulacro y pruebas de aislamiento de Seguridad en verde.
7. **Candado por nombre de rama** (CO-01): un PR de Condominios desde una rama `claude/...` no lo revisa nadie. Corrección: que el candado decida por los archivos tocados.

---

## 14. Fases posteriores (lugar dejado, nada construido)
Portería remota (un guarda atiende varias entradas por cámara y abre a distancia) · programa `.exe` con cámaras fijas y lectura de placas · control de barrera conectado · central subcontratada con unidad móvil · cobro en línea · cobro por residente · reservas de áreas comunes (lista de invitados a garita) · multas con evidencia del guarda · asambleas y votaciones por valor del inmueble (abogado por país) · cámaras IP en monitoreo.

---

## 15. Preguntas pendientes para Isaac
1. Freno de falsas alarmas del residente (sección 5.4).
2. Si la cuenta de condominio va como fila de `companies` con tipo (recomendado) o tabla propia (sección 3.1). Es técnica: la puede decidir el revisor.
3. Plantillas "Simple" y "Completo": qué interruptores trae cada una. Se propone en el primer PR de pantallas para que Isaac la vea.
4. Las fases posteriores de la sección 14, una por una, cuando se cierre la primera versión.

---

## 16. Orden de construcción propuesto (cuando Isaac dé el sí, después de F1 y F2 del plan de arreglos)
Cada paso es un PR; ninguno empieza sin el anterior visto en pantalla.
1. **Base y frontera (sin cambio visible):** candado por archivos tocados; chequeo de módulo completo en todas las funciones del módulo; prueba de aislamiento `condo_aislamiento.sql`; los errores dejan de tragarse.
2. **Mudanza de carpeta:** `lib/screens/condo/` se separa en `lib/condominio/` (Condominios) y portal del cliente (Seguridad). Solo mover, sin cambiar funciones.
3. **Cuenta de condominio, Dirección y estructura con niveles** (cambio compartido, PR aparte).
4. **Avisos que llegan:** registro del teléfono del residente, quién leyó, compartir en WhatsApp, avisos dirigidos.
5. **Portería simple:** jornada del portero, cola propia, autorización por nombre + casa, "Preguntar a la casa", "Adentro ahora", salida obligatoria.
6. **Hora de salida y recorrido**, con bandeja propia del condominio.
7. **Reglas de la portería y plantillas:** repartos, casilleros, paquetes.
8. **Datos de visitas:** plazos, huella y apertura justificada.
9. **Reportes y libro de cuenta.**
10. **El enchufe:** funciones-puente de Seguridad (PR de Seguridad con contrato), qué ve el residente de la seguridad, guarda como portero.
11. **Alerta vecinal** y, al final, **pánico con respuesta garantizada** (con revisor).

Prueba de cierre de la primera versión: un condominio de prueba en staging, un residente en teléfono, un portero en tableta y un administrador en web; flujo completo "autorizo → llega → registro → no sale a su hora → recorrido → falta", visto en pantalla, más el caso "nadie responde".

---

## 17. Cómo trabajan los hilos en Condominios (para no repetir los errores de Seguridad)
Errores de Seguridad que esto evita (auditoría 2026-12-20): construir a lo ancho sin probar de punta a punta, parches por reemplazo de texto, reglas duplicadas, errores tragados que la pantalla muestra como "todo bien", CI que no frena, avisos "enviados" que no llegan.
1. **Un tramo a la vez**, en el orden de la sección 16. El siguiente no se abre hasta que Isaac vea el anterior en pantalla, incluido el caso "nadie responde".
2. **Cada PR cita la sección del contrato que cumple.** Lo que no está en el contrato no se construye: el hilo se detiene y pregunta al coordinador.
3. **Una regla, un lugar:** buscar (`grep` en `supabase/migrations` y `lib`) antes de escribir; reutilizar.
4. **Prohibido modificar funciones por reemplazo de texto** (`pg_get_functiondef` + `replace`). Cada función completa en su migración. Prueba automática: toda función del módulo tiene chequeo de módulo.
5. **Prueba de aislamiento obligatoria** en cada PR de base (condominio A no ve B, residente no ve otra casa, condominio no ve nada de guardas sin enchufe).
6. **Errores nunca tragados.** "Enviado" = entregado al teléfono, no encolado.
7. **Revisor independiente** (otro Claude que no construyó) en todo PR que toque base; sin "pasa" escrito no se fusiona.
8. **Candado por archivos tocados**, no por nombre de rama (primer PR del paso 1).
9. **Hilos livianos:** cada hilo lee solo su sección del contrato y los archivos que toca; un trabajo pesado a la vez. Base y funciones en Fable/Opus; pantallas y pruebas simples en Sonnet.
10. **Dos personas:** ramas `condo/<quien>/<tema>` y `front/<quien>/<tema>`; el otro revisa antes de fusionar.
11. **Dudas y supuestos, en tres tipos:**
    - *Regla de negocio que no está en el contrato:* el hilo se detiene y no supone. La pasa al coordinador, que junta varias y se las lleva a Isaac en un solo mensaje con opciones. La respuesta se escribe en este contrato.
    - *Detalle técnico que no cambia lo que se ve:* lo decide el hilo con el revisor; queda escrito en el PR.
    - *Detalle de pantalla o texto:* el hilo asume lo más simple, lo anota en "Supuestos" del PR, e Isaac lo confirma o corrige al verlo en pantalla.
