# Documento técnico – BFN Arquitectura Medallion

**Curso:** ISW-623 Bases de Datos Avanzadas · **Proyecto 02**

> Estado: completo para la Parte 1 (estructura y control) y la Parte 5 (saldos, orquestación y pruebas). Las secciones marcadas **[Parte 2]**, **[Parte 3]** y **[Parte 4]** las completa cada responsable cuando integre sus SPs. Las cifras de la sección 7 vienen de los datos sintéticos de `pruebas/00_Datos_Sinteticos_Parte5.sql`. Se reemplazan por las de la corrida integrada con `BFN_Operacional`.

## 1. Objetivo

Integrar la información de `BFN_Operacional`, los tipos de cambio (CSV) y las sucursales (Excel) en un modelo dimensional. La solución sigue una arquitectura Medallion (Bronze → Silver → Gold), está hecha 100 % en T-SQL con procedimientos almacenados (sin SSIS) e incluye auditoría, control de errores y carga incremental. La moneda base es el colón costarricense (CRC).

## 2. Arquitectura

Una sola base, `BFN_Medallion`, con un esquema por capa. El diagrama, el modelo dimensional y el detalle de las tablas están en [`arquitectura_medallion.md`](arquitectura_medallion.md).

| Capa | Contenido |
|---|---|
| `bronze` | Copia fiel de las fuentes, con `IdIngesta`, `IdEjecucion`, `FechaIngesta` y `Origen` |
| `silver` | Datos limpios y validados por llave de negocio; tablas de trabajo de saldos |
| `gold` | 7 dimensiones y 2 hechos (`FactTransacciones`, `FactSaldosConsolidados`) |
| `ctl` | Corridas maestras, auditoría por SP, watermarks, errores, reglas y pasos del orquestador |

## 3. Instalación y ejecución

Desde la raíz del repositorio, con `BFN_Operacional` restaurada:

```powershell
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -i sql\00_setup\99_Ejecutar_Todo.sql
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -i sql\05_orquestacion\master_medallion_00_Instalar_Parte5.sql
```

Luego se instalan los scripts de las Partes 2, 3 y 4 **[Partes 2–4: indicar el script de instalación]**. Después se ejecuta:

```sql
EXEC ctl.usp_Master_Medallion @TipoCarga = 'Inicial';   -- primera carga
EXEC ctl.usp_Master_Medallion;                          -- cargas incrementales
```

## 4. Orquestación

`ctl.usp_Master_Medallion` (`sql/05_orquestacion/master_medallion_02_Orquestador.sql`) ejecuta Bronze → Silver → Gold en el orden que define la tabla `ctl.PasoOrquestacion` (`master_medallion_01_Pasos.sql`).

| Orden | Fase | Parte | SPs |
|---|---|---|---|
| 110–180 | Bronze | 2 | `bronze.usp_Cargar_*` (maestros, saldo inicial, transacciones, TipoCambio, Sucursal) |
| 210–270 | Silver maestros | 3 | `silver.usp_Cargar_*` (Moneda … TipoCambio) |
| 310–370 | Gold dimensiones | 3 | `gold.usp_Cargar_Dim*` |
| 410 | Silver transacciones | 4 | `silver.usp_Cargar_Transaccion` |
| 510 | Gold transacciones | 4 | `gold.usp_Cargar_FactTransacciones` |
| 610–620 | Silver saldos | 5 | `silver.usp_Cargar_SaldoMovimiento`, `silver.usp_Cargar_SaldoCuentaMensual` |
| 710 | Gold saldos | 5 | `gold.usp_Cargar_FactSaldosConsolidados` |

Funcionamiento:

1. Abre la corrida en `ctl.EjecucionMaestra` con `TipoCarga` igual a `Inicial` o `Incremental`.
2. Verifica que existan todos los SPs activos. Si falta alguno, cierra la corrida en `Error` y no ejecuta nada. Con `@OmitirFaltantes = 1` se salta los SPs que falten, lo que sirve mientras se integran las partes, y los lista en el mensaje de la corrida.
3. Con `@ReiniciarWatermarks = 1`, que solo se permite en una carga `Inicial`, pone todas las marcas en 0.
4. Ejecuta cada paso con `@IdEjecucionMaestra`. Cada SP abre y cierra su propia auditoría. Al primer error, la corrida queda en `Error` con el paso que falló y no se ejecutan los siguientes, porque dependen de él.
5. Cierra la corrida en `Exitoso` y devuelve el resumen de `ctl.vw_ResumenEjecuciones`.

Si una parte usa otro nombre para un SP, basta con actualizar su fila en `ctl.PasoOrquestacion`; el orquestador no cambia. Un paso también se puede desactivar con `Activo = 0`.

## 5. Procesos por capa

### 5.1 Bronze [Parte 2]

*Pendiente: SPs, fuente de cada uno, manejo de CSV/Excel y watermarks `bronze`.*

### 5.2 Silver maestros y Gold dimensiones [Parte 3]

*Pendiente: validaciones y reglas por entidad, homologación, carga de dimensiones y miembro `-1`.*

### 5.3 Transacciones [Parte 4]

*Pendiente: normalización de fechas, deduplicación, conversión a CRC y desdoble `E`/`R` en `FactTransacciones`.*

### 5.4 Saldos consolidados [Parte 5]

Flujo: `silver.Transaccion` → `silver.SaldoMovimiento` → `silver.SaldoCuentaMensual` → `gold.FactSaldosConsolidados`.

#### `silver.usp_Cargar_SaldoMovimiento`

- **Lote incremental:** transacciones de `silver.Transaccion` cuya `FechaActualizacion` sea mayor que la watermark `('silver', 'SaldoMovimiento')`.
- **Solo aprobadas:** solo las transacciones con `Estado = 'A'` generan movimientos.
- **Desdoble:** un tipo sin destino genera una fila `N` en la cuenta origen. Una transferencia genera `E` en la cuenta origen (naturaleza de origen, débito) y `R` en la cuenta destino (naturaleza de destino, crédito). El monto queda en la moneda de la cuenta.
- **Validaciones** (se registran en `ctl.Errores` sin duplicarse):

  | Regla | Motivo |
  |---|---|
  | `SAL_MOV_TIPO_NO_EXISTE` | Tipo de transacción inexistente |
  | `SAL_MOV_TRANSF_INVALIDA` | Transferencia sin destino o con la misma cuenta en ambos lados |
  | `SAL_MOV_CUENTA_NO_EXISTE` | Cuenta origen o destino inexistente |
  | `SAL_MOV_MONEDA_DISTINTA` | La moneda de la transacción no es la de la cuenta afectada |
  | `SAL_MOV_SIN_SALDO_INICIAL` | La cuenta no tiene saldo inicial |
  | `SAL_MOV_ANTERIOR_SALDO_INI` | Movimiento con fecha anterior al saldo inicial |

  Si un lado de una transferencia falla, se descarta la transacción completa, para no afectar a una sola de las dos cuentas.
- **Reemplazo:** un `MERGE` con `DELETE` sustituye los movimientos de cada transacción del lote. Por eso, si una transacción deja de estar aprobada o cambia de monto, sus movimientos se corrigen o se eliminan.

#### `silver.usp_Cargar_SaldoCuentaMensual`

- **Grano:** una fila por cuenta y mes, desde el mes del saldo inicial hasta el último periodo con movimientos. Los meses sin movimientos también se generan, para no romper el arrastre.
- **Primer periodo:** su `SaldoInicial` es el saldo inicial de la cuenta. Si hay varios, se toma el más antiguo.
- **Periodos siguientes:** su `SaldoInicial` es el `SaldoFinal` del mes anterior. Se calcula con una suma acumulada: `SUM(...) OVER (PARTITION BY IdCuenta ORDER BY mes)`.
- **Saldo final:** `SaldoFinal = SaldoInicial + TotalCreditos − TotalDebitos`, en la moneda de la cuenta. Además lo garantiza un `CHECK`.
- **Tipo de cambio de cierre:** es el último TC del mes en `silver.TipoCambio` para la moneda, y 1 para CRC. Si un periodo no tiene TC, se registra `SAL_SIN_TC_CIERRE`; nunca se asume 1 para USD o EUR.
- **Saldo en CRC:** `SaldoFinalCRC = ROUND(SaldoFinal × TipoCambioCierre, 2)`.
- **Recálculo completo con `MERGE` que solo actualiza lo que cambió:** una transacción atrasada corrige su mes y todos los siguientes, y las filas sin cambios conservan su `FechaActualizacion`.

#### `gold.usp_Cargar_FactSaldosConsolidados`

- **Incremental:** lee las filas de `silver.SaldoCuentaMensual` con `FechaActualizacion` mayor que la watermark `('gold', 'FactSaldosConsolidados')`. También reintenta las filas que aún no llegaron al hecho.
- **Llaves:**

  | Llave | Origen |
  |---|---|
  | `CuentaKey`, `ClienteKey`, `SucursalKey` | `DimCuenta` |
  | `MonedaKey` | `DimMoneda` |
  | `FechaKey` | `DimFecha`, último día del mes |
  | `SaldoCuentaKey` | `DimSaldoCuenta`, o `-1` |

- **Rechazos:** una fila sin cuenta en `DimCuenta` o sin fecha de cierre en `DimFecha` se rechaza con `GLD_LLAVE_NO_RESUELTA`. Una fila sin TC de cierre, con `SAL_SIN_TC_CIERRE`.
- **Medidas adicionales:** `CantidadMovimientos` (movimientos aprobados del mes) y `SaldoInicialCRC = ROUND(SaldoInicial × TipoCambioCierre, 2)`.
- **Carga:** un `MERGE` sobre `UNIQUE (CuentaKey, Periodo)` inserta o actualiza solo lo que cambió, y se eliminan las filas que ya no existen en silver.

## 6. Auditoría, errores e incremental

| Mecanismo | Implementación |
|---|---|
| Corrida maestra | `ctl.EjecucionMaestra`: tipo de carga, inicio, fin, estado y mensaje (pasos ejecutados, omitidos o el paso que falló) |
| Auditoría por SP | `ctl.Auditoria`: extraídos, insertados, actualizados, rechazados, estado, mensaje y duración |
| Errores | `ctl.Errores`: capa, proceso, tabla, llave, código de regla, motivo y fila original en JSON. Un rechazo no se repite al reejecutar |
| Incremental | `ctl.Watermark` por capa y entidad. La Parte 5 usa `('silver', 'SaldoMovimiento')` (`FechaActualizacion` de `silver.Transaccion`) y `('gold', 'FactSaldosConsolidados')` (`FechaActualizacion` de `silver.SaldoCuentaMensual`) |

En los SPs de saldos, *extraídos* tiene un significado distinto en cada uno:

| SP | Extraídos |
|---|---|
| `SaldoMovimiento` | Transacciones del lote |
| `SaldoCuentaMensual` | Filas recalculadas |
| `FactSaldosConsolidados` | Filas de silver leídas |

*Rechazados* son los errores nuevos que registró esa ejecución.

## 7. Pruebas

Scripts en `pruebas/`, ejecutados con `sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -i pruebas\<script>.sql`:

| Script | Propósito |
|---|---|
| `00_Datos_Sinteticos_Parte5.sql` | Datos de prueba en silver y gold si el pipeline real aún no cargó |
| `01_Prueba_Carga_Inicial.sql` | Vacía las tablas de saldos y ejecuta el orquestador en modo `Inicial` |
| `02_Prueba_Reejecucion.sql` | Reejecuta sin cambios: no debe insertar ni actualizar |
| `03_Prueba_Incremental.sql` | Inserta 4 transacciones (en `BFN_Operacional` si el pipeline está integrado) y reejecuta |
| `04_Verificacion_Saldos.sql` | 14 reglas que deben dar 0 errores, auditoría y rechazos |
| `90_Reiniciar_Medallion.sql` | Deja la base sin datos para repetir una carga inicial completa |

### 7.1 Resultados con datos sintéticos

Datos sintéticos: 12 cuentas (6 en CRC, 3 en USD, 2 en EUR y 1 sin saldo inicial) y 484 transacciones de enero 2025 a enero 2026.

| Prueba | Proceso | Extraídos | Insertados | Actualizados | Rechazados |
|---|---|---|---|---|---|
| Inicial | `SaldoMovimiento` | 484 | 501 | 0 | 4 |
| Inicial | `SaldoCuentaMensual` | 143 | 143 | 0 | 0 |
| Inicial | `FactSaldosConsolidados` | 143 | 143 | 0 | 0 |
| Reejecución | `SaldoMovimiento` | 0 | 0 | 0 | 0 |
| Reejecución | `SaldoCuentaMensual` | 143 | 0 | 0 | 0 |
| Reejecución | `FactSaldosConsolidados` | 0 | 0 | 0 | 0 |
| Incremental | `SaldoMovimiento` | 5 | 5 | 0 | 0 |
| Incremental | `SaldoCuentaMensual` | 143 | 0 | 22 | 0 |
| Incremental | `FactSaldosConsolidados` | 22 | 0 | 22 | 0 |

- **Inicial:** 11 cuentas × 13 meses = 143 saldos. Total en CRC: 163 903 772,84. Los 4 rechazos son los casos sembrados a propósito, uno por regla: cuenta sin saldo inicial, moneda distinta, transferencia sin destino y fecha anterior al saldo inicial.
- **Reejecución:** filas y total en CRC idénticos (143 filas y 163 903 772,84). No hubo duplicados.
- **Incremental:** se cargaron 4 transacciones nuevas y una pendiente pasó a aprobada.
  - El depósito pendiente 9103 no generó movimientos.
  - La transferencia 9102 generó `E` y `R`.
  - El depósito atrasado 9104 (junio 2025) corrigió junio y el arrastre hasta enero 2026.
  - En total se actualizaron 22 saldos y no se insertó ninguno.
- **Verificación:** las 14 reglas de `04_Verificacion_Saldos.sql` dieron 0 errores después de cada prueba. Entre ellas están el arrastre, el TC de cierre y un recálculo independiente desde `silver.Transaccion`.
- **Orquestador:** se probaron tres casos de error.
  - Faltan SPs: la corrida queda en `Error` y no ejecuta nada.
  - `@ReiniciarWatermarks` en una carga incremental: se rechaza.
  - Un paso que falla: la corrida se detiene en ese paso y lo registra.

### 7.2 Resultados de la corrida integrada

*Pendiente: repetir las pruebas 01 a 04 con el pipeline completo y `BFN_Operacional`, y adjuntar las evidencias en `docs/evidencias/`.*

## 8. Decisiones y limitaciones

| Tema | Decisión |
|---|---|
| Moneda distinta a la de la cuenta | Se rechaza, como en el Proyecto 01. No se convierte entre monedas extranjeras |
| Varios saldos iniciales para una cuenta | Se usa el más antiguo. Los movimientos anteriores a él se rechazan |
| Periodo final | El último mes con movimientos aprobados. Todas las cuentas llegan hasta él |
| Recálculo de `SaldoCuentaMensual` | Completo en cada corrida (cuentas × meses es pequeño). Solo las filas que cambian se escriben y pasan a gold |
| Watermark de `FactSaldosConsolidados` | Usa la `FechaActualizacion` de `silver.SaldoCuentaMensual` y no la de `silver.Transaccion`, porque es la fuente directa del hecho |
| Dependencia de la Parte 4 | El incremental de saldos supone que `silver.usp_Cargar_Transaccion` actualiza `FechaActualizacion` cuando cambia una transacción |
| `DimFecha` | Debe incluir los últimos días de cada mes. Si falta uno, la fila se rechaza con `GLD_LLAVE_NO_RESUELTA` y se reintenta en la siguiente corrida |
| Error ya registrado | No se vuelve a contar como rechazado en las reejecuciones |
