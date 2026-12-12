# Arquitectura Medallion – BFN (Proyecto 02)

**Curso:** ISW-623 Bases de Datos Avanzadas · **Parte 1:** estructura base, DDL y control

Solución 100 % SQL (T-SQL y procedimientos almacenados, sin SSIS). Una sola base, `BFN_Medallion`, con un esquema por capa. Así los procedimientos de una capa leen la anterior sin nombres de tres partes, y `ctl` es común a todas.

## 1. Diagrama de arquitectura

```mermaid
flowchart LR
    subgraph F["Fuentes"]
        OP[("BFN_Operacional<br/>SQL Server")]
        CSV["02_TipoCambio.csv"]
        XLS["03_Sucursales.xlsx"]
    end

    subgraph M["BFN_Medallion"]
        direction LR
        subgraph B["bronze · crudo"]
            B1["Cliente · Cuenta · Moneda<br/>TipoTransaccion · SaldoInicialCuenta<br/>Transaccion"]
            B2["TipoCambio · Sucursal<br/>(+ tablas _Archivo de aterrizaje)"]
        end
        subgraph S["silver · limpio y validado"]
            S1["Maestros y catálogos<br/>Moneda · TipoTransaccion · Sucursal<br/>Cliente · Cuenta · SaldoInicialCuenta · TipoCambio"]
            S2["Transaccion<br/>(fecha normalizada, sin duplicados, MontoCRC)"]
            S3["SaldoMovimiento<br/>SaldoCuentaMensual"]
        end
        subgraph G["gold · dimensional"]
            G1["7 dimensiones<br/>DimFecha · DimMoneda · DimSucursal<br/>DimTipoTransaccion · DimCliente<br/>DimCuenta · DimSaldoCuenta"]
            G2["FactTransacciones"]
            G3["FactSaldosConsolidados"]
        end
        C[("ctl · control<br/>EjecucionMaestra · Auditoria<br/>Watermark · Errores · ReglaValidacion")]
    end

    OP -->|"incremental<br/>(watermark)"| B1
    CSV -->|BULK INSERT| B2
    XLS --> B2
    B1 --> S1
    B2 --> S1
    B1 --> S2
    S1 --> G1
    S2 --> G2
    S2 --> S3 --> G3
    G1 --> G2
    G1 --> G3

    B -. auditoría / watermark .-> C
    S -. rechazos / auditoría / watermark .-> C
    G -. auditoría / watermark .-> C
```

Orden de ejecución que impone el orquestador (`master_medallion_*`, Parte 5):

```mermaid
flowchart LR
    I["ctl.usp_EjecucionMaestra_Inicio"] --> BZ["Bronze<br/>maestros, archivos,<br/>transacciones"]
    BZ --> SM["Silver<br/>maestros y catálogos"]
    SM --> GD["Gold<br/>7 dimensiones"]
    BZ --> ST["Silver<br/>transacciones"]
    GD --> GT["Gold<br/>FactTransacciones"]
    ST --> GT
    ST --> SS["Silver<br/>saldos mensuales"]
    GD --> GS["Gold<br/>FactSaldosConsolidados"]
    SS --> GS
    GT --> FIN["ctl.usp_EjecucionMaestra_Fin"]
    GS --> FIN
```

## 2. Capas

| Capa | Propósito | Reglas de diseño |
|---|---|---|
| `bronze` | Copia fiel de las fuentes | Columnas de negocio nulas y con el tipo del origen; los archivos como texto. Cada fila tiene `IdIngesta` (identity), `IdEjecucion`, `FechaIngesta` y `Origen`. No se limpia ni se rechaza nada. |
| `silver` | Datos limpios, tipados y validados | PK = llave de negocio (una fila por entidad, carga con `MERGE`). Fechas normalizadas, textos homologados, duplicados eliminados. Lo que no pasa una regla va a `ctl.Errores`. Trabaja con llaves de negocio. |
| `gold` | Modelo dimensional para análisis | Llave sustituta + llave de negocio `UNIQUE` en cada dimensión; miembro `-1` "No definido". Solo 2 hechos. Carga idempotente. |
| `ctl` | Gobierno del proceso | Auditoría por proceso y por corrida maestra, watermarks por capa y entidad, errores con código de regla. |

### 2.1 Bronze

| Tabla | Fuente | Carga sugerida |
|---|---|---|
| `bronze.Cliente`, `Cuenta`, `Moneda`, `TipoTransaccion` | `BFN_Operacional` | Snapshot completo por ejecución (append con su `IdEjecucion`) |
| `bronze.SaldoInicialCuenta` | `BFN_Operacional` | Incremental por `IdSaldoInicial` |
| `bronze.Transaccion` | `BFN_Operacional` | Incremental por `IdRegistroOrigen` (el `IdTransaccion` puede venir nulo o repetido) |
| `bronze.TipoCambio` ← `TipoCambio_Archivo` | `02_TipoCambio.csv` (separador `;`) | `BULK INSERT` a la tabla `_Archivo` y copia con metadatos |
| `bronze.Sucursal` ← `Sucursal_Archivo` | `03_Sucursales.xlsx` | `OPENROWSET` (proveedor ACE) o el Excel exportado a CSV |

`bronze.Transaccion.FechaTransaccion` es `varchar(30)` a propósito: en el origen vienen formatos mezclados y se normalizan en Silver.

### 2.2 Silver

| Tabla | PK | Dueño |
|---|---|---|
| `silver.Moneda`, `TipoTransaccion`, `Sucursal`, `Cliente`, `Cuenta`, `SaldoInicialCuenta` | llave de negocio | Parte 3 |
| `silver.TipoCambio` | `(CodigoMoneda, Fecha)` | Parte 3 |
| `silver.Transaccion` | `IdTransaccion` | Parte 4 |
| `silver.SaldoMovimiento` | `(IdTransaccion, TipoMovimiento)` | Parte 5 |
| `silver.SaldoCuentaMensual` | `(IdCuenta, Periodo)` | Parte 5 |

- `silver.Transaccion` incluye `TipoCambioCRC` y `MontoCRC` (TC del día de la transacción; 1 para CRC).
- `silver.SaldoMovimiento` contiene solo movimientos con `Estado = 'A'`, ya desdoblados (una transferencia genera `E` y `R`).
- `silver.SaldoCuentaMensual` tiene el arrastre (`SaldoInicial` = `SaldoFinal` del mes anterior) y el TC de cierre. Un `CHECK` garantiza `SaldoFinal = SaldoInicial + TotalCreditos − TotalDebitos`.

### 2.3 Gold

```mermaid
erDiagram
    DimFecha ||--o{ FactTransacciones : FechaKey
    DimCuenta ||--o{ FactTransacciones : CuentaKey
    DimCliente ||--o{ FactTransacciones : ClienteKey
    DimSucursal ||--o{ FactTransacciones : SucursalKey
    DimTipoTransaccion ||--o{ FactTransacciones : TipoTransaccionKey
    DimMoneda ||--o{ FactTransacciones : MonedaKey
    DimFecha ||--o{ FactSaldosConsolidados : FechaKey
    DimCuenta ||--o{ FactSaldosConsolidados : CuentaKey
    DimCliente ||--o{ FactSaldosConsolidados : ClienteKey
    DimSucursal ||--o{ FactSaldosConsolidados : SucursalKey
    DimMoneda ||--o{ FactSaldosConsolidados : MonedaKey
    DimSaldoCuenta ||--o{ FactSaldosConsolidados : SaldoCuentaKey
    DimCliente ||--o{ DimCuenta : ClienteKey
    DimSucursal ||--o{ DimCuenta : SucursalKey
    DimMoneda ||--o{ DimCuenta : MonedaKey
    DimCuenta ||--o{ DimSaldoCuenta : CuentaKey

    FactTransacciones {
        bigint TransaccionKey PK
        bigint IdTransaccion UK
        char TipoMovimiento UK "N, E, R"
        char Naturaleza "D, C"
        decimal MontoOriginal
        decimal TipoCambioAplicado
        decimal MontoCRC
    }
    FactSaldosConsolidados {
        bigint SaldoConsolidadoKey PK
        int CuentaKey UK
        int Periodo UK "yyyymm"
        decimal SaldoInicial
        decimal TotalCreditos
        decimal TotalDebitos
        decimal SaldoFinal
        decimal TipoCambioCierre
        decimal SaldoFinalCRC
    }
```

| Hecho | Grano | Llave de idempotencia |
|---|---|---|
| `gold.FactTransacciones` | Un movimiento por fila; una transferencia = 2 filas (`E` débito en origen, `R` crédito en destino) | `UNIQUE (IdTransaccion, TipoMovimiento)` |
| `gold.FactSaldosConsolidados` | Una fila por cuenta y mes (`FechaKey` = último día del mes) | `UNIQUE (CuentaKey, Periodo)` |

`DimFecha.FechaKey` usa el formato `yyyymmdd` e incluye `Periodo` (`yyyymm`) y `EsFinDeMes` para unir los saldos.

## 3. Capa de control (`ctl`)

| Objeto | Uso |
|---|---|
| `ctl.EjecucionMaestra` | Una fila por corrida del orquestador (`Inicial` / `Incremental`) |
| `ctl.Auditoria` | Una fila por SP: capa, proceso, entidad, extraídos, insertados, actualizados, rechazados, estado, mensaje y duración |
| `ctl.Watermark` | Última llave (`UltimoId`) o fecha (`UltimaFecha`) procesada, por `(Capa, Entidad)`. Cada capa lleva su propia marca para poder ejecutarse sola |
| `ctl.Errores` | Rechazos con `CodigoRegla`, motivo y fila original. No se duplican al re-ejecutar |
| `ctl.ReglaValidacion` | Catálogo de códigos de regla (`TRX_MONTO_INVALIDO`, `CTA_CLIENTE_NO_EXISTE`, ...) |
| `ctl.vw_ResumenEjecuciones`, `ctl.vw_ErroresPorRegla` | Consultas para las evidencias |

Watermarks iniciales:

| Capa | Entidad | Qué guarda |
|---|---|---|
| bronze | `Transaccion` | `IdRegistroOrigen` máximo extraído del operacional |
| bronze | `SaldoInicialCuenta` | `IdSaldoInicial` máximo extraído |
| silver | `Transaccion` | `IdIngesta` máximo de `bronze.Transaccion` procesado |
| silver | `SaldoInicialCuenta` | `IdIngesta` máximo de `bronze.SaldoInicialCuenta` procesado |
| gold | `FactTransacciones` | `IdRegistroOrigen` máximo cargado al hecho |
| gold | `FactSaldosConsolidados` | `UltimaFecha` = `FechaActualizacion` máxima de `silver.Transaccion` considerada |

Procedimientos:

| Procedimiento | Descripción |
|---|---|
| `ctl.usp_EjecucionMaestra_Inicio @TipoCarga, @IdEjecucionMaestra OUT` | Abre la corrida maestra |
| `ctl.usp_EjecucionMaestra_Fin @IdEjecucionMaestra, @Estado, @Mensaje` | Cierra la corrida |
| `ctl.usp_Auditoria_Inicio @Capa, @Proceso, @Entidad, @IdEjecucionMaestra, @IdEjecucion OUT` | Abre la auditoría de un SP |
| `ctl.usp_Auditoria_Fin @IdEjecucion, @Extraidos, @Insertados, @Actualizados, @Rechazados, @Estado, @Mensaje` | Cierra la auditoría. Con `@Rechazados = NULL` cuenta las filas de `ctl.Errores` de la ejecución |
| `ctl.usp_Auditoria_Error @IdEjecucion` | Dentro de un `CATCH`: marca `Error` con el mensaje del error actual |
| `ctl.usp_Error_Registrar ...` | Registra un rechazo si no existía |
| `ctl.usp_Watermark_Obtener @Capa, @Entidad, @UltimoId OUT, @UltimaFecha OUT` | Lee la marca (0 si no existe) |
| `ctl.usp_Watermark_Actualizar @Capa, @Entidad, @UltimoId, @UltimaFecha, @IdEjecucion` | Avanza la marca; nunca la retrocede |
| `ctl.usp_Watermark_Reiniciar @Capa, @Entidad` | Pone marcas en 0 para probar una carga inicial |

### 3.1 Plantilla de un SP de carga

Todos los SPs de las Partes 2 a 5 siguen este esquema:

```sql
CREATE OR ALTER PROCEDURE silver.usp_Cargar_Transaccion
    @IdEjecucionMaestra int = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @IdEjecucion int, @Desde bigint, @Hasta bigint,
            @Extraidos int = 0, @Insertados int = 0, @Actualizados int = 0;

    EXEC ctl.usp_Auditoria_Inicio 'silver', 'silver.usp_Cargar_Transaccion',
         'silver.Transaccion', @IdEjecucionMaestra, @IdEjecucion OUTPUT;
    BEGIN TRY
        EXEC ctl.usp_Watermark_Obtener 'silver', 'Transaccion', @Desde OUTPUT;
        SELECT @Hasta = MAX(IdIngesta) FROM bronze.Transaccion;

        BEGIN TRAN;
            -- 1. leer bronze WHERE IdIngesta > @Desde AND IdIngesta <= @Hasta
            -- 2. INSERT set-based a ctl.Errores de las filas que fallan una regla
            --    (con NOT EXISTS para no duplicar el rechazo)
            -- 3. MERGE de las válidas a silver.Transaccion
            EXEC ctl.usp_Watermark_Actualizar 'silver', 'Transaccion', @Hasta, NULL, @IdEjecucion;
        COMMIT;

        EXEC ctl.usp_Auditoria_Fin @IdEjecucion, @Extraidos, @Insertados, @Actualizados;  -- rechazados: se cuentan solos
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC ctl.usp_Auditoria_Error @IdEjecucion;
        THROW;
    END CATCH
END;
```

Un rechazo masivo (set-based) se registra así:

```sql
INSERT INTO ctl.Errores (IdEjecucion, Capa, Proceso, TablaOrigen, LlaveRegistro, CodigoRegla, Motivo, DatoOriginal)
SELECT @IdEjecucion, 'silver', 'silver.usp_Cargar_Transaccion', 'bronze.Transaccion',
       CAST(b.IdTransaccion AS varchar(100)), 'TRX_MONTO_INVALIDO', N'Monto nulo, cero o negativo',
       (SELECT b.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
FROM bronze.Transaccion b
WHERE b.IdIngesta > @Desde AND b.IdIngesta <= @Hasta
  AND ISNULL(b.Monto, 0) <= 0
  AND NOT EXISTS (SELECT 1 FROM ctl.Errores e
                  WHERE e.Capa = 'silver' AND e.TablaOrigen = 'bronze.Transaccion'
                    AND e.LlaveRegistro = CAST(b.IdTransaccion AS varchar(100))
                    AND e.CodigoRegla = 'TRX_MONTO_INVALIDO');
```

## 4. Quién lee y escribe qué

| Parte | Lee | Escribe |
|---|---|---|
| 1 · Anthony | — | DDL de las 4 capas y SPs `ctl` |
| 2 · Douglas | `BFN_Operacional`, CSV, Excel | `bronze.*`, watermarks `bronze` |
| 3 · Alejandro G. | `bronze` maestros y archivos | `silver` maestros y `TipoCambio`, `gold.Dim*` |
| 4 · Jorge | `bronze.Transaccion`, `silver` maestros, `gold.Dim*` | `silver.Transaccion`, `gold.FactTransacciones` |
| 5 · Alejandro U. | `silver.Transaccion`, `silver.SaldoInicialCuenta`, `silver.TipoCambio`, `gold.Dim*` | `silver.SaldoMovimiento`, `silver.SaldoCuentaMensual`, `gold.FactSaldosConsolidados`, orquestador |

Todas las partes escriben en `ctl.Auditoria` y `ctl.Errores` con los SPs anteriores.

## 5. Instalación

1. Restaurar `BFN_Operacional`.
2. Desde la raíz del repositorio:

   ```powershell
   sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -i sql\00_setup\99_Ejecutar_Todo.sql
   ```

   O en SSMS con *Query → SQLCMD Mode*. También se pueden ejecutar los scripts uno por uno en este orden:

   | # | Script |
   |---|---|
   | 1 | `sql/00_setup/00_Crear_BD_Esquemas.sql` |
   | 2 | `sql/04_control/01_Control_Tablas.sql` |
   | 3 | `sql/04_control/02_Control_Procedimientos.sql` |
   | 4 | `sql/01_bronze/01_Bronze_Tablas.sql` |
   | 5 | `sql/02_silver/01_Silver_Tablas.sql` |
   | 6 | `sql/03_gold/01_Gold_Dimensiones.sql` |
   | 7 | `sql/03_gold/02_Gold_Hechos.sql` |
   | 8 | `sql/00_setup/98_Verificar_Estructura.sql` (debe mostrar 0 objetos faltantes) |

Todos los scripts son idempotentes: se pueden volver a ejecutar sin errores ni duplicados. Requieren SQL Server 2016 SP1 o superior (`CREATE OR ALTER`).
