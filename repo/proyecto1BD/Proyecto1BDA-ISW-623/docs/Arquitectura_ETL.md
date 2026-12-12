# Arquitectura de la Solución ETL de Tres Capas – BFN

**Curso:** ISW-623 Bases de Datos Avanzadas  
**Proyecto:** Proyecto 01 – Integración de Datos Bancarios (Banco Financiero Nacional)  
**Entregable #2:** Diagrama y especificación de arquitectura de la solución ETL  

---

## 1. Diagrama General de Arquitectura

![Diagrama de Arquitectura ETL](./Diagrama_Arquitectura_ETL.svg)

---

## 2. Vista Estructural en Mermaid

```mermaid
flowchart LR
    subgraph C1["Capa 1: Fuentes de Datos"]
        OP[("SQL Server\nBFN_Operacional\n(Clientes, Cuentas, Monedas,\nTipos, Saldos, Transacciones)")]
        CSV["Archivo CSV\n02_TipoCambio.csv\n(Tasas USD y EUR -> CRC)"]
        XLS["Archivo Excel\n03_Sucursales.xlsx\n(Catálogo de Sucursales)"]
    end

    subgraph E1["Proceso SSIS: ETL 01"]
        M1[["Master_ETL01_Stage.dtsx\nExtracción Operacional e Ingesta\ncon Watermark Incremental"]]
    end

    subgraph C2["Capa 2: Área de Preparación (BFN_Stage)"]
        STG[("Tablas dbo.Stg_*\nStg_Cliente, Stg_Cuenta,\nStg_Moneda, Stg_SaldoInicialCuenta,\nStg_TipoTransaccion, Stg_Transaccion,\nStg_TipoCambio, Stg_Sucursal_Excel")]
        CTL[("Subsistema de Gobierno dbo.Ctl_*\n• Ctl_AuditoriaETL\n• Ctl_ControlIncremental\n• Ctl_Errores")]
    end

    subgraph E2["Proceso SSIS: ETL 02"]
        P_DIM[["1. Paquetes de Dimensiones\nLimpieza, Homologación,\nValidación y Carga Idempotente"]]
        P_FACT[["2. Paquetes de Hechos\nConversión a CRC, Doble Movimiento\nen Transferencias y Saldos de Cierre"]]
        P_DIM --> P_FACT
    end

    subgraph C3["Capa 3: Data Warehouse (BFN_DW)"]
        DIMS[("7 Dimensiones (Orden 1)\nDimFecha, DimMoneda, DimSucursal,\nDimTipoTransaccion, DimCliente,\nDimCuenta, DimSaldoCuenta")]
        FACTS[("2 Tablas de Hechos (Orden 2)\n• FactTransacciones\n• FactSaldosConsolidados")]
        DIMS -. "Surrogate Keys (Lookup)" .-> P_FACT
    end

    OP --> M1
    CSV --> M1
    XLS --> M1
    M1 --> STG
    M1 <--> CTL
    STG --> P_DIM
    STG --> P_FACT
    P_DIM --> DIMS
    P_FACT --> FACTS
    P_DIM <--> CTL
    P_FACT <--> CTL
```

---

## 3. Descripción de las Tres Capas y Procesos

### 3.1 Capa 1 – Fuentes de Datos (Orígenes)
La solución integra tres fuentes heterogéneas sin permitir cargas directas hacia el Data Warehouse:
1. **`BFN_Operacional` (SQL Server):** Fuente transaccional exclusiva para transacciones bancarias, saldos iniciales de cuentas, clientes, cuentas, monedas y tipos de transacción, accedida mediante administradores de conexión `OLE DB` parametrizados.
2. **`02_TipoCambio.csv` (Archivo Plano CSV):** Fuente externa delimitada por `;` con el histórico diario de tipos de cambio de `USD` y `EUR` respecto al colón costarricense (`CRC`).
3. **`03_Sucursales.xlsx` (Archivo Excel):** Catálogo externo con la ubicación geográfica (`Provincia`, `Canton`), código, nombre y estado de las sucursales bancarias.

---

### 3.2 Proceso SSIS `ETL 01` – Operacional y Archivos hacia Stage
Orquestado de forma independiente por `Master_ETL01_Stage.dtsx`:
* **Extracción desacoplada:** Traslada los datos desde SQL Server, CSV y Excel hacia las tablas temporales de `BFN_Stage`.
* **Carga incremental:** Consulta la marca de agua (`UltimoIdProcesado`) mediante `dbo.usp_Incremental_Obtener` antes de extraer transacciones/entidades operacionales y la actualiza al finalizar con `dbo.usp_Incremental_Actualizar`, evitando reprocesar o duplicar registros ante ejecuciones repetidas.
* **Sello de lote:** Cada fila cargada en `BFN_Stage` conserva `FechaCarga` e `IdEjecucion` vinculado a `dbo.Ctl_AuditoriaETL`.

---

### 3.3 Capa 2 – Área de Preparación (`BFN_Stage`) y Gobierno Transversal
Base de datos intermedia en SQL Server dividida funcionalmente en dos bloques:

| Bloque | Tablas / Objetos en `BFN_Stage` | Propósito en la Arquitectura |
| :--- | :--- | :--- |
| **Preparación (`Stg_*`)** | `Stg_Cliente`, `Stg_Cuenta`, `Stg_Moneda`, `Stg_SaldoInicialCuenta`, `Stg_TipoTransaccion`, `Stg_Transaccion`, `Stg_TipoCambio`, `Stg_Sucursal_Excel` | Almacenar los datos extraídos con tolerancia de tipos (por ejemplo fechas y montos provenientes de archivos externos en texto) para validarlos de forma controlada en `ETL 02`. |
| **Auditoría (`Ctl_AuditoriaETL`)** | `usp_Auditoria_Inicio`, `usp_Auditoria_Fin` | Registrar `IdEjecucion`, `NombrePaquete`, `FechaInicio`, `FechaFin`, `RegistrosExtraidos`, `RegistrosCargados`, `RegistrosRechazados` y `Estado` (`EnProceso`, `Exitoso`, `Error`). |
| **Incremental (`Ctl_ControlIncremental`)** | `usp_Incremental_Obtener`, `usp_Incremental_Actualizar` | Persistir `UltimoIdProcesado` y `UltimaFechaProcesada` por entidad para garantizar cargas incrementales e idempotentes. |
| **Errores (`Ctl_Errores`)** | `usp_Error_Registrar` | Aislar registros inconsistentes, duplicados o que incumplan reglas de negocio registrando `TablaOrigen`, `LlaveRegistro`, `Motivo` y `DatoOriginal`. |

---

### 3.4 Proceso SSIS `ETL 02` – Stage hacia Data Warehouse
Orquestado de manera independiente por `Master_ETL02_DW.dtsx` respetando una secuencia estricta en dos fases:

1. **Fase A – Limpieza, Validación y Carga de Dimensiones (Orden 1):**
   * Estandarización de cadenas (`TRIM`, homologación de códigos ISO y códigos de sucursal), conversión segura de tipos y validación de obligatoriedad/integridad.
   * Desvío automático de registros inválidos o duplicados hacia `dbo.Ctl_Errores` sin abortar el lote válido.
   * Garantía de integridad referencial mediante miembros especiales `-1` (`No definido`) e inserción/actualización idempotente (`Lookup`) sobre las 7 dimensiones.
2. **Fase B – Transformaciones Financieras y Carga de Hechos (Orden 2):**
   * **Moneda base `CRC`:** Toda transacción en `USD` o `EUR` se convierte a `CRC` aplicando el tipo de cambio de la fecha correspondiente, conservando tanto `MontoOriginal` como `MontoCRC`.
   * **Doble movimiento en transferencias (`FactTransacciones`):** Cada transferencia bancaria se desdobla en dos registros: `'E'` (envía / débito en cuenta origen) y `'R'` (recibe / crédito en cuenta destino), mientras que las demás operaciones registran `'N'`.
   * **Consolidación mensual de saldos (`FactSaldosConsolidados`):** Considera únicamente transacciones aprobadas (`Estado = 'A'`), toma como saldo inicial del primer período el valor de `DimSaldoCuenta`, encadena los meses siguientes (`SaldoInicial` del mes actual = `SaldoFinal` del mes anterior) y calcula `SaldoFinalCRC` con el **tipo de cambio de cierre del período**.

---

### 3.5 Capa 3 – Data Warehouse (`BFN_DW`)
Modelo dimensional en constelación optimizado para consultas analíticas y estratégicas:
* **Dimensiones (7):** `DimFecha`, `DimMoneda`, `DimSucursal`, `DimTipoTransaccion`, `DimCliente`, `DimCuenta` y `DimSaldoCuenta`.
* **Tablas de Hechos (2):**
  * `FactTransacciones` — protegida contra duplicados mediante `UQ_FactTrans_Negocio (IdTransaccion, TipoMovimiento)`.
  * `FactSaldosConsolidados` — protegida contra duplicados mediante `UQ_FactSaldos_CuentaPeriodo (CuentaKey, FechaKey)`.
