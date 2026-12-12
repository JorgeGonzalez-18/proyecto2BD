# Parte 3 — Capa Silver (Maestros y Catálogos) y Capa Gold (7 Dimensiones)

**Rama:** `feature/p3-silver-dims`  
**Responsable:** Alejandro Gómez  
**Base de datos destino:** `BFN_Medallion` (esquemas `bronze`, `silver`, `gold`, `ctl`)

---

## 1. Alcance y Archivos Propios

Esta parte implementa el flujo vertical completo de **Maestros y Catálogos** desde `bronze.*` hacia `silver.*` (con limpieza, homologación, deduplicación, control incremental por `IdIngesta` y envío de rechazos sin duplicados a `ctl.Errores`), seguido de la carga idempotente mediante `MERGE` (detección de cambios reales vía `EXCEPT`) hacia las **7 dimensiones** de `gold.*` garantizando el miembro `-1` (*No definido*).

| Capa | Archivo | Procedimientos incluidos |
|---|---|---|
| Silver | `sql/02_silver/silver_maestros_reglas.sql` | `silver.usp_Registrar_Reglas_Maestros` (semilla idempotente de 43 reglas en `ctl.ReglaValidacion`) |
| Silver | `sql/02_silver/silver_maestros_catalogos.sql` | `silver.usp_Cargar_Moneda`, `silver.usp_Cargar_Sucursal`, `silver.usp_Cargar_TipoTransaccion` |
| Silver | `sql/02_silver/silver_maestros_tipocambio.sql` | `silver.usp_Cargar_TipoCambio` (catálogo tipado `DATE` / `DECIMAL(18,4)` listo para Parte 4 y Parte 5) |
| Silver | `sql/02_silver/silver_maestros_entidades.sql` | `silver.usp_Cargar_Cliente`, `silver.usp_Cargar_Cuenta`, `silver.usp_Cargar_SaldoInicialCuenta` |
| Silver | `sql/02_silver/silver_maestros_orquestador.sql` | `silver.usp_Cargar_Maestros_Silver` |
| Gold | `sql/03_gold/gold_dim_catalogos.sql` | `gold.usp_Cargar_DimFecha`, `gold.usp_Cargar_DimMoneda`, `gold.usp_Cargar_DimSucursal`, `gold.usp_Cargar_DimTipoTransaccion` |
| Gold | `sql/03_gold/gold_dim_entidades.sql` | `gold.usp_Cargar_DimCliente`, `gold.usp_Cargar_DimCuenta`, `gold.usp_Cargar_DimSaldoCuenta` |
| Gold | `sql/03_gold/gold_dim_orquestador.sql` | `gold.usp_Cargar_Dimensiones_Gold`, `gold.usp_Ejecutar_Parte3_Silver_Dimensiones` |

---

## 2. Flujo de Datos e Integración con las Demás Partes

```mermaid
flowchart LR
    subgraph P2["Parte 2: Bronze"]
        BM["bronze.Moneda"]
        BS["bronze.Sucursal"]
        BT["bronze.TipoTransaccion"]
        BTC["bronze.TipoCambio"]
        BCLI["bronze.Cliente"]
        BCTA["bronze.Cuenta"]
        BSAL["bronze.SaldoInicialCuenta"]
    end

    subgraph P3S["Parte 3: Silver (Maestros y Catálogos)"]
        SM["silver.Moneda"]
        SS["silver.Sucursal"]
        ST["silver.TipoTransaccion"]
        STC["silver.TipoCambio"]
        SCLI["silver.Cliente"]
        SCTA["silver.Cuenta"]
        SSAL["silver.SaldoInicialCuenta"]
    end

    subgraph CTL["Parte 1: Control (ctl)"]
        ERR["ctl.Errores + ctl.ReglaValidacion"]
        AUD["ctl.Auditoria + ctl.Watermark"]
    end

    subgraph P3G["Parte 3: Gold (7 Dimensiones)"]
        DF["gold.DimFecha"]
        DM["gold.DimMoneda"]
        DS["gold.DimSucursal"]
        DT["gold.DimTipoTransaccion"]
        DCLI["gold.DimCliente"]
        DCTA["gold.DimCuenta"]
        DSAL["gold.DimSaldoCuenta"]
    end

    BM --> SM --> DM
    BS --> SS --> DS
    BT --> ST --> DT
    BTC --> STC
    BCLI --> SCLI --> DCLI
    BCTA --> SCTA --> DCTA
    BSAL --> SSAL --> DSAL

    DM & DS & DCLI --> DCTA
    DCTA & DM --> DSAL

    P3S -. "Rechazos (CodigoRegla)" .-> ERR
    P3S & P3G -. "Métricas y Watermarks" .-> AUD
```

### Llamada desde el Orquestador Maestro (Parte 5 — `master_medallion`)

El orquestador maestro puede invocar cada capa por separado o mediante el punto de entrada unificado, pasando `@IdEjecucionMaestra`:

```sql
-- Opción A: por capa dentro del flujo Bronze -> Silver -> Gold
EXEC silver.usp_Cargar_Maestros_Silver  @IdEjecucionMaestra = @IdEjecucionMaestra;
-- (Aquí pueden correr silver_transacciones de Parte 4 usando silver.TipoCambio ya limpio)
EXEC gold.usp_Cargar_Dimensiones_Gold   @IdEjecucionMaestra = @IdEjecucionMaestra;
-- (Después corren gold.FactTransacciones de Parte 4 y gold.FactSaldosConsolidados de Parte 5)

-- Opción B: ejecución vertical completa de Parte 3
EXEC gold.usp_Ejecutar_Parte3_Silver_Dimensiones @IdEjecucionMaestra = @IdEjecucionMaestra;
```

---

## 3. Contrato con `ctl.*` (Parte 1)

Todos los procedimientos usan los objetos estándar del esquema `ctl`:

- `ctl.usp_Auditoria_Inicio (@Capa, @Proceso, @Entidad, @IdEjecucionMaestra, @IdEjecucion OUTPUT)`
- `ctl.usp_Auditoria_Fin (@IdEjecucion, @Extraidos, @Insertados, @Actualizados, @Rechazados, @Estado, @Mensaje)`
- `ctl.usp_Auditoria_Error (@IdEjecucion)`: dentro del `CATCH`; toma el mensaje de `ERROR_MESSAGE()`.
- `ctl.usp_Error_Registrar (@IdEjecucion, @Capa, @Proceso, @TablaOrigen, @LlaveRegistro, @CodigoRegla, @Motivo, @DatoOriginal)`: no duplica un rechazo ya registrado.
- `ctl.usp_Watermark_Obtener (@Capa, @Entidad, @UltimoId OUTPUT)`
- `ctl.usp_Watermark_Actualizar (@Capa, @Entidad, @UltimoId, @UltimaFecha, @IdEjecucion)`: solo avanza la marca.

`@Capa` va en minúscula (`'silver'`, `'gold'`). Insertados y actualizados se separan con `OUTPUT $action` de cada `MERGE`. El catálogo de reglas se guarda en `ctl.ReglaValidacion` con su `Severidad` (`ERROR` o `WARNING`).

> **Watermark por `IdIngesta` en Silver (las 7 entidades, catálogos incluidos):** Bronze (Parte 2) guarda un snapshot completo de maestros, tipos de cambio y sucursales en cada corrida. Filtrar por `WHERE b.IdIngesta > @UltimoIdIngesta` hace que Silver lea solo el snapshot nuevo. Así un registro de un snapshot anterior no se marca como duplicado, se procesan **altas** y **modificaciones**, y las filas con llave de negocio `NULL` llegan a `ctl.Errores`. Si una tabla `bronze.*` se trunca y recarga desde `1`, el procedimiento lo detecta (`@MaxBronzeIngesta < @UltimoIdIngesta`) y evalúa desde `0`.

---

## 4. Reglas de Limpieza, Homologación y Validación en Silver

| Entidad | Homologación y Limpieza | Reglas de Rechazo (`CodigoRegla`) |
|---|---|---|
| `silver.Moneda` | `TRIM` de espacios/tabs/saltos, `CodigoISO` en mayúsculas, inferencia segura de `EsBase` | `MON_ID_INVALIDO`, `MON_ISO_INVALIDO`, `MON_NOMBRE_VACIO`, `MON_BASE_INCONSISTENTE`, `MON_DUP_ID` |
| `silver.Sucursal` | `TRY_CONVERT` para IDs provenientes de Excel (`"1.0"` → `1`), `CodigoSucursal` en mayúsculas, `Provincia`/`Canton` vacíos → `'No especificada'`/`'No especificado'`, `Estado` homologado (`A/ACTIVA/1` → `'A'`, `I/INACTIVA/0` → `'I'`) | `SUC_ID_INVALIDO`, `SUC_CODIGO_VACIO`, `SUC_NOMBRE_VACIO`, `SUC_ESTADO_INVALIDO`, `SUC_DUP_CODIGO` |
| `silver.TipoTransaccion` | `Codigo` y naturalezas en mayúsculas; si `RequiereDestino = 0`, fuerza `NaturalezaDestino = NULL` | `TTR_ID_INVALIDO`, `TTR_CODIGO_VACIO`, `TTR_NOMBRE_VACIO`, `TTR_NAT_ORIGEN_INV`, `TTR_NAT_DESTINO_INV`, `TTR_DUP_ID` |
| `silver.TipoCambio` | `TRY_CONVERT(DATE, ...)`, normalización de separador decimal `,` → `.` a `DECIMAL(18,4)`, `CodigoMoneda` en mayúsculas | `TC_FECHA_INVALIDA`, `TC_MONEDA_INVALIDA`, `TC_TASA_INVALIDA`, `TC_DUP_FECHA_MONEDA` |
| `silver.Cliente` | `Identificacion` en mayúsculas, `Correo` en minúsculas, vacíos a `NULL`, `Estado` homologado a `'A'`/`'I'` | `CLI_ID_INVALIDO`, `CLI_IDENT_VACIA`, `CLI_NOMBRE_VACIO`, `CLI_APELLIDO_VACIO`, `CLI_FNAC_INVALIDA`, `CLI_SIN_CONTACTO`, `CLI_CORREO_INVALIDO`, `CLI_ESTADO_INVALIDO`, `CLI_DUP_ID` |
| `silver.Cuenta` | `NumeroCuenta`, `CodigoSucursal` y `TipoCuenta` en mayúsculas (`'NO DEFINIDO'` si vacío), `Estado` en `('A','I','C')` | `CTA_ID_INVALIDO`, `CTA_NUMERO_VACIO`, `CTA_CLIENTE_INVALIDO`, `CTA_SUCURSAL_VACIA`, `CTA_MONEDA_INVALIDA`, `CTA_FAPERTURA_NULA`, `CTA_ESTADO_INVALIDO`, `CTA_DUP_ID` |
| `silver.SaldoInicialCuenta` | Conversión segura de `FechaSaldoInicial` y `SaldoInicial >= 0` | `SAL_ID_INVALIDO`, `SAL_CUENTA_INVALIDA`, `SAL_FECHA_NULA`, `SAL_MONTO_NEGATIVO`, `SAL_MONEDA_INVALIDA`, `SAL_DUP_ID` |

---

## 5. Resultados Validados en LocalDB (`BFN_Operacional` + `02_TipoCambio.csv` + `03_Sucursales`)

1. **Carga inicial:**
   - `silver.Moneda = 4`, `silver.Sucursal = 10`, `silver.TipoTransaccion = 5`, `silver.TipoCambio = 730`, `silver.Cliente = 195` (5 clientes rechazados: IDs `5, 10, 15, 20, 25`), `silver.Cuenta = 300`, `silver.SaldoInicialCuenta = 300`.
   - `gold.DimFecha = 2923` (2020–2027 + miembro `-1`), `gold.DimMoneda = 5`, `gold.DimSucursal = 11`, `gold.DimTipoTransaccion = 6`, `gold.DimCliente = 196`, `gold.DimCuenta = 301` (las 10 cuentas asociadas a los 5 clientes rechazados resuelven `ClienteKey = -1`), `gold.DimSaldoCuenta = 301`.
2. **Reejecución idempotente sin cambios:**
   - Los 14 procedimientos (`7 Silver` + `7 Gold`) finalizaron con `RegistrosCargados = 0` y `0` errores duplicados en `ctl.Errores`.
3. **Autorreparación de llaves sustitutas (`Self-Healing Lookup`):**
   - Si un cliente rechazado inicialmente se corrige en un lote posterior, entra a `gold.DimCliente` y la siguiente ejecución de `gold.usp_Cargar_DimCuenta` actualiza automáticamente sus cuentas de `ClienteKey = -1` al nuevo `ClienteKey` real gracias a la comparación por `EXCEPT` en el `MERGE`.
