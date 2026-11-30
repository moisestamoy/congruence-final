# Auditoría de Congruence — 30 nov 2026

Tres auditorías de solo lectura sobre la app nativa (rendimiento, diseño, funcionalidad).
Este archivo es el plan que se ejecuta de noche en `feat/pilares`. No se toca `main`.
Al final se añade abajo la sección **Resultado** con lo que cambió de verdad.

## Qué se encontró (resumen)

- **Lentitud:** nada derivado se guarda en caché. La racha recorre hasta 366 días varias
  veces por redibujado; la proyección de finanzas se recalcula entera en cada pantalla;
  las listas se reconstruyen desde JSON en cada lectura; cada cambio escribe un archivo
  completo en el hilo principal; la sincronización de cada 60 s reescribe finanzas aunque
  nada haya cambiado; el fondo usa desenfoques grandes.
- **Datos en riesgo:** un registro mal formado puede borrar el historial de un hábito y
  propagarlo a la nube; dos descargas solapadas pueden deshacer un cambio reciente; un
  refresco de sesión doble puede cerrar la sesión; las marcas automáticas del Diario no
  se suben; los toques en widgets se pueden perder o invertir.
- **Fallos de lógica:** la app abierta de noche sigue en "ayer"; hábitos archivados
  cuentan en el porcentaje; notas de madrugada caen en el día siguiente; "Empezar de
  cero" revive marcas del Diario; "5€ café" se guarda como nota y no como gasto.
- **Diseño:** el lenguaje visual es coherente, pero un tercio de las superficies ignora
  los tokens (14 radios, 25 tamaños de letra, 6 estilos de tarjeta, 7 anchos de hoja).
  Pilares no se alcanza en iPhone, las hojas no hacen scroll en iPhone, casi nada tiene
  etiquetas de accesibilidad, no existe deshacer.
- **Sin tests** en ningún lado.
- **Web antigua:** si se abre, puede pisar tareas y pilares de la app nativa.

## Plan (en orden; cada fase compila, se confirma y se sube)

1. **Datos seguros.** Decodificación tolerante de registros; archivo ilegible → copia de
   seguridad y bloqueo de subida; descargas sin solapes; refresco de sesión único; marcas
   del Diario que sí se suben; bandeja de widgets sin pérdidas y con estado, no alternar;
   finanzas sin reescritura si no cambió nada.
2. **Rapidez.** Caché por revisión en hábitos (porcentaje, racha, 90 días), finanzas
   (proyecciones, permitido de hoy) y estadísticas; mutaciones de tareas en lote;
   formateadores compartidos; escritura a disco fuera del hilo principal y con espera;
   Pilares con borrador local; fondo con gradientes en vez de desenfoques; snapshot de
   widgets con espera.
3. **Lógica.** Cambio de día con la app abierta; archivados fuera del porcentaje; fecha
   de creación de hábitos; notas de madrugada en su día; "Empezar de cero" coherente con
   el Diario; recordatorio que se cancela al cumplir; gasto rápido con €.
4. **Pulido sin cambiar el aspecto.** Pilares en iPhone; hojas con scroll en iPhone;
   Esc/Enter en todas las hojas; teclados correctos; etiquetas de accesibilidad; colores
   y radios a tokens; textos (aquí, Alquiler, Correo, Listo); borrar prototipos muertos;
   atajos visibles en el menú (⌘, ⌘N ⌘F).
5. **Funciones para el día a día.** Marcar hábitos desde la barra de menú; archivar
   hábitos en vez de borrarlos; deshacer (⌘Z) en borrados; exportar y restaurar copias
   desde Configuración.
6. **Cierre.** Compilar Mac e iPhone, probar en pantalla, relanzar la app, escribir
   **Resultado** y **Propuestas de diseño** (lo visible que necesita tu visto bueno).

## Lo que NO se hace sin ti

- Cambios visibles de diseño (una sola tarjeta, una sola hoja, cabeceras, colores de
  nivel en claro, tipografía dinámica): quedan como propuestas.
- Tocar la web o `main`, desplegar `ai-coach`, WHOOP (faltan tus secretos).

---

# Resultado (mañana del 30 nov)

Cinco commits en `feat/pilares`, todos compilados para Mac y simulador de iPhone:

| Fase | Commit | Qué entró |
|---|---|---|
| 1 Datos seguros | `d7d59b01` | Registros rotos ya no borran historial; archivo ilegible va a cuarentena y no se sube; una sola descarga y un solo refresco de sesión a la vez; marcas del Diario que sí se suben; bandeja de widgets sin pérdidas |
| 2 Rapidez | `ae5b3658` | Caché de porcentaje, racha, 90 días, proyecciones y estadísticas; listas sin reconstruir; formateadores compartidos; escritura a disco en segundo plano; fondo y anillo sin desenfoques |
| 3 Lógica | `1bc0bb5e` | Cambio de día con la app abierta; archivados y días anteriores a crear un hábito fuera del porcentaje; notas de madrugada en su día; "Empezar de cero" coherente; "5€ café" como gasto |
| 4 Pulido | `04d63df3` | Pilares en iPhone; hojas con scroll; Esc/Enter; teclados; accesibilidad; textos; ⌘, y atajos de Hábitos; aviso de archivo ilegible y de sincronización caída |
| 5 Día a día | `78a1fa11` | Hábitos en la barra de menú; archivar y restaurar hábitos; deshacer ⌘Z; exportar todo y restaurar copias |

## Qué se probó de verdad

- `native/Tests/run.sh`: 87 comprobaciones de lógica pura, todas pasan.
- Motor de finanzas nuevo contra el anterior: idéntico en 300 documentos aleatorios y en el archivo real.
- Fondo nuevo contra el anterior: diferencia máxima 4/255 por píxel.
- En pantalla (Mac, versión nueva, datos reales): abre sin fallos, Hábitos, Finanzas, Tareas,
  Estadísticas y Configuración se ven igual que antes; marcar y desmarcar un hábito actualiza
  anillo, racha y estadísticas; aparecen "Exportar todo" y "Copias de seguridad".

## Qué NO se probó

- ⌘Z en la ventana real (el menú Deshacer estaba deshabilitado con la app en segundo plano).
- Hábitos desde la barra de menú, archivar/restaurar, exportar y restaurar una copia.
- Sincronización contra la nube con dos dispositivos, cambio de día a las 5:00, recordatorios.
- Modo claro, iPhone en simulador en pantalla, widgets, VoiceOver.
- No se midió la velocidad con Instruments; la mejora se deduce del código.

Copia de los datos locales de antes de abrir la versión nueva:
`~/Library/Application Support/Congruence-backups/antes-auditoria-20261130-0854/`.

## Pendiente que no se hizo

- Filas de la tabla de finanzas más livianas, borrador local en Pilares, arranque anticipado del sonido.
- Fusión de finanzas entre Mac e iPhone (hoy gana el último que escribe).
- La web antigua puede pisar tareas y pilares: no abrirla hasta decidir (dejarla de solo lectura o retirarla).
- Conector de Claude y add-expense: números y zona horaria no coinciden del todo con la app;
  el arreglo de "1.500" en add-expense está en el repo pero sin desplegar.
- ⌘N/⌘F como entradas reales del menú, recordatorios de tareas, búsqueda global, fechas en lenguaje natural.
- Widget instalado: hay que reinstalarlo para que use la bandeja nueva.

# Propuestas de diseño (necesitan tu visto bueno)

1. **Una sola tarjeta.** Hoy hay 6 estilos; unificar en el de Hábitos, con variante teñida para avisos.
2. **Una sola hoja.** Tres anchos (420/480/560), título a 18, Cancelar a la izquierda y botón de acento a la derecha.
3. **Colores de nivel en modo claro.** Los niveles 4 y 6 quedan casi invisibles sobre el cielo.
4. **Cabeceras iguales.** Título a 34 con fecha debajo en todas las secciones (Finanzas va a 40, Pilares a 30, Hábitos no tiene).
5. **Un navegador de día/mes** compartido por Hábitos, Diario y Finanzas, con botón "Hoy".
6. **Estados al pasar el cursor y de foco** visibles en botones de icono y campos.
7. **Un estado vacío** común (línea en serif itálica más acción).
8. **Texto tenue más legible en oscuro** y mínimo de 9 pt en etiquetas.
9. **Un solo nombre:** "Estabilidad" o "Congruencia"; "objetivo" o "hábito".
10. **Sombras y colores sueltos:** las 6 sombras negras, el naranja de la racha en iPhone y el ámbar de Finanzas, a tokens.
11. **iPhone:** estado vacío e "+ Nuevo hábito" en el inicio, gestos de deslizar, hojas pequeñas a media altura.
12. **Tipografía dinámica** en iPhone (reduce 25 tamaños a unos 8).
13. **Widgets:** colores adaptados a modo claro y un widget de Mes.
