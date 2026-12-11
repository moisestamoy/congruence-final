# Congruence — Webhook de Gastos (Edge Function)

## Descripción

Edge Function de Supabase que permite registrar gastos en Congruence
desde fuentes externas como **iPhone Shortcuts** (Apple Pay / Revolut).

Escribe directamente en la tabla `user_data` de Supabase, que el frontend
ya sincroniza automáticamente en el próximo ciclo de `SupabaseSync.tsx`.

---

## Setup inicial

### 1. Instalar Supabase CLI (si no lo tienes)

```bash
brew install supabase/tap/supabase
```

### 2. Vincular al proyecto

```bash
supabase link --project-ref vbtshztpqlliytgbdjzm
```

### 3. Setear los secrets en Supabase

```bash
# Tu token secreto — ponlo también en el iPhone Shortcut
supabase secrets set WEBHOOK_SECRET=elige_un_token_seguro

# Tu UUID de usuario en Supabase Auth
# Lo encuentras en: Supabase Dashboard → Authentication → Users
supabase secrets set USER_ID=tu-uuid-de-supabase-auth
```

### 4. Deploy de la Edge Function

```bash
supabase functions deploy add-expense --project-ref vbtshztpqlliytgbdjzm
```

---

## URL del endpoint

```
https://vbtshztpqlliytgbdjzm.supabase.co/functions/v1/add-expense
```

---

## Uso del endpoint

### Request

```http
POST https://vbtshztpqlliytgbdjzm.supabase.co/functions/v1/add-expense
Content-Type: application/json

{
  "amount": 12.50,
  "category": "Food",
  "date": "2026-04-02",
  "note": "Almuerzo",
  "token": "TU_WEBHOOK_SECRET"
}
```

### Campos

| Campo      | Tipo     | Requerido | Descripción                        |
|------------|----------|-----------|------------------------------------|
| `amount`   | number   | ✅         | Importe positivo (ej: 12.50)       |
| `category` | string   | ✅         | Categoría del gasto                |
| `date`     | string   | ✅         | Formato YYYY-MM-DD                 |
| `note`     | string   | ❌         | Nota opcional                      |
| `token`    | string   | ✅         | WEBHOOK_SECRET para autenticación  |

### Categorías disponibles

**Salidas:**
`🍔 Comida`, `🚕 Transporte`, `🎬 Entretenimiento`, `💊 Salud`, `📚 Educación`, 
`📦 Otros`, `🏠 Alquiler`, `💳 Tarjeta de crédito`, `🛒 Supermercado`, 
`💡 Servicios`, `🔄 Suscripciones`, `🐾 Mascotas`, `✈️ Viajes`, `💻 Tecnología`, 
`🛠️ Herramienta de trabajo`, `📉 Inversiones`, `🧠 Inversión en mentoría`

**Entradas:**
`💰 Salario`, `🤝 Comisiones`, `🏦 Préstamo`, `📈 Inversiones`, `🎁 Regalo`, `🪙 Otros ingresos`

Se acepta cualquier categoría, pero para que coincidan visualmente en la app se recomienda usar exactamente estos textos con sus emojis correspondientes.

### Respuestas

```jsonc
// 200 — OK
{ "success": true, "expense": { "id": "...", "date": "...", "amount": 12.5, "category": "Food" }, "message": "Expense of 12.5 registered in Food" }

// 401 — Token inválido
{ "error": "Unauthorized: invalid token" }

// 400 — Datos inválidos
{ "error": "Validation failed", "details": ["amount must be a positive number"] }

// 500 — Error de servidor
{ "error": "Database write error", "details": "..." }
```

---

## iPhone Shortcut

Una vez deployada la función, configura el atajo con:

- **URL**: `https://vbtshztpqlliytgbdjzm.supabase.co/functions/v1/add-expense`
- **Method**: POST
- **Headers**: `Content-Type: application/json`
- **Body (JSON)**:
  ```json
  {
    "amount": [IMPORTE],
    "category": "Food",
    "date": "[FECHA_HOY_YYYY-MM-DD]",
    "note": "[DESCRIPCION]",
    "token": "TU_WEBHOOK_SECRET"
  }
  ```

---

## Test rápido con curl

```bash
curl -X POST https://vbtshztpqlliytgbdjzm.supabase.co/functions/v1/add-expense \
  -H "Content-Type: application/json" \
  -d '{
    "amount": 5.00,
    "category": "Food",
    "date": "2026-04-02",
    "note": "Test desde terminal",
    "token": "TU_WEBHOOK_SECRET"
  }'
```

---

## Arquitectura

```
iPhone Shortcut
      │
      │  POST /functions/v1/add-expense
      ▼
Supabase Edge Function (add-expense)
      │  Valida token + datos
      │  Lee user_data.finances_data
      │  Añade DailyRealExpense al array realExpenses[]
      │  Upsert → user_data
      ▼
Supabase DB (user_data)
      │
      │  SupabaseSync.tsx lo detecta en el próximo mount/sync
      ▼
Congruence Frontend (useFinanceStore)
```

---

## Versión actual (noviembre 2026)

- **Clave**: se manda en el cuerpo (`"token"`) o en la cabecera `x-shortcut-key`. Vive en el secreto
  `SHORTCUT_KEY` de Supabase; la sección de `WEBHOOK_SECRET` de arriba es de la versión anterior.
- **Banco**: manda `"account"` (o `"card"`) con el nombre de la tarjeta o del banco. Si coincide con uno
  de tus bancos de Finanzas, el gasto sale de ese banco.
- **Monto**: acepta `12.5`, `"12,50"` y `"€12,50"`.
- **Fecha**: `YYYY-MM-DD`, `30/11/2026`, o nada (hoy).
- **Categoría**: opcional; sin ella va a `📦 Otros`.
- **Probar sin anotar**: agrega `"dryRun": true` y responde lo que entendió, sin guardar nada.
- **Moneda**: el gasto se guarda siempre en la moneda de la app (euros). Si el monto trae código o símbolo
  (`"ARS 17.000"`, `"US$ 20"`, `"€12,50"`) o mandas `"currency": "ARS"`, se usa esa. Un `$` solo o un número
  sin nada se toma como la moneda del país donde está tu dispositivo (la zona horaria que sube la app, o
  `"tz"` si la mandas). Se convierte al cambio del día y el monto original queda en la nota
  (`Club House · ARS 69.833,33`). Si no se consigue el cambio, responde 502 y no anota nada.
- **Sin duplicados**: manda `"id"` (uno por pago, lo arma el atajo con la fecha y hora). Si ese id ya está
  guardado, no se anota otra vez y responde `"duplicate": true`. Así el atajo puede reintentar tranquilo.
- **Pendientes**: el atajo guarda cada gasto en un archivo antes de enviarlo y lo manda en `"pending"`
  (una línea JSON por gasto). Los que no estaban se anotan; los repetidos se ignoran por su id.
  Con `"success": true` el atajo puede vaciar el archivo.
