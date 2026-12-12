/* =====================================================================
   Parte 1 - Capa Gold: tablas de hechos
   Solo 2 hechos: FactTransacciones (Parte 4) y FactSaldosConsolidados (Parte 5).
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ===== FactTransacciones =====
   Grano: un movimiento por fila.
   Una transferencia genera 2 filas: 'E' (envia, cuenta origen, debito)
   y 'R' (recibe, cuenta destino, credito). El resto de tipos usa 'N'.
   Idempotencia: UNIQUE (IdTransaccion, TipoMovimiento).                 */
IF OBJECT_ID('gold.FactTransacciones') IS NULL
CREATE TABLE gold.FactTransacciones (
    TransaccionKey      bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_FactTransacciones PRIMARY KEY,

    -- Llaves a dimensiones
    FechaKey            int NOT NULL CONSTRAINT FK_FactTrx_Fecha    REFERENCES gold.DimFecha (FechaKey),
    CuentaKey           int NOT NULL CONSTRAINT FK_FactTrx_Cuenta   REFERENCES gold.DimCuenta (CuentaKey),
    ClienteKey          int NOT NULL CONSTRAINT FK_FactTrx_Cliente  REFERENCES gold.DimCliente (ClienteKey),
    SucursalKey         int NOT NULL CONSTRAINT FK_FactTrx_Sucursal REFERENCES gold.DimSucursal (SucursalKey),
    TipoTransaccionKey  int NOT NULL CONSTRAINT FK_FactTrx_Tipo     REFERENCES gold.DimTipoTransaccion (TipoTransaccionKey),
    MonedaKey           int NOT NULL CONSTRAINT FK_FactTrx_Moneda   REFERENCES gold.DimMoneda (MonedaKey),
    CuentaContraparteKey int NULL    CONSTRAINT FK_FactTrx_Contraparte REFERENCES gold.DimCuenta (CuentaKey),

    -- Dimensiones degeneradas / llaves de negocio
    IdTransaccion       bigint       NOT NULL,
    IdRegistroOrigen    bigint       NULL,
    TipoMovimiento      char(1)      NOT NULL,   -- N normal / E envia / R recibe
    Naturaleza          char(1)      NOT NULL,   -- D debito / C credito
    NumeroReferencia    varchar(40)  NULL,
    Descripcion         varchar(200) NULL,
    Estado              char(1)      NOT NULL,

    -- Medidas: moneda original y equivalente en CRC
    MontoOriginal       decimal(18,2) NOT NULL,                 -- siempre positivo
    TipoCambioAplicado  decimal(18,4) NOT NULL CONSTRAINT DF_FactTrx_TC DEFAULT (1),
    MontoCRC            decimal(18,2) NOT NULL,
    MontoFirmadoCRC AS (CASE WHEN Naturaleza = 'C' THEN MontoCRC ELSE -MontoCRC END),

    FechaCarga          datetime2(3) NOT NULL CONSTRAINT DF_FactTrx_FechaCarga DEFAULT (SYSDATETIME()),
    FechaActualizacion  datetime2(3) NULL,
    IdEjecucion         int          NULL,

    CONSTRAINT CK_FactTrx_TipoMov    CHECK (TipoMovimiento IN ('N','E','R')),
    CONSTRAINT CK_FactTrx_Naturaleza CHECK (Naturaleza IN ('D','C')),
    CONSTRAINT CK_FactTrx_Monto      CHECK (MontoOriginal > 0 AND MontoCRC > 0),
    CONSTRAINT CK_FactTrx_TC         CHECK (TipoCambioAplicado > 0),
    CONSTRAINT UQ_FactTrx_Negocio    UNIQUE (IdTransaccion, TipoMovimiento)
);
GO

/* ===== FactSaldosConsolidados =====
   Grano: una fila por cuenta y por periodo (mes).
   Solo transacciones aprobadas (Estado = 'A').
   SaldoInicial: 1er periodo = DimSaldoCuenta; siguientes = SaldoFinal del mes anterior.
   SaldoFinalCRC = SaldoFinal * TipoCambioCierre (TC de cierre del periodo). */
IF OBJECT_ID('gold.FactSaldosConsolidados') IS NULL
CREATE TABLE gold.FactSaldosConsolidados (
    SaldoConsolidadoKey bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_FactSaldosConsolidados PRIMARY KEY,

    CuentaKey        int NOT NULL CONSTRAINT FK_FactSaldos_Cuenta  REFERENCES gold.DimCuenta (CuentaKey),
    FechaKey         int NOT NULL CONSTRAINT FK_FactSaldos_Fecha   REFERENCES gold.DimFecha (FechaKey),  -- ultimo dia del mes
    ClienteKey       int NOT NULL CONSTRAINT FK_FactSaldos_Cliente REFERENCES gold.DimCliente (ClienteKey),
    SucursalKey      int NOT NULL CONSTRAINT FK_FactSaldos_Sucursal REFERENCES gold.DimSucursal (SucursalKey),
    MonedaKey        int NOT NULL CONSTRAINT FK_FactSaldos_Moneda  REFERENCES gold.DimMoneda (MonedaKey),
    SaldoCuentaKey   int NOT NULL CONSTRAINT FK_FactSaldos_SaldoCuenta REFERENCES gold.DimSaldoCuenta (SaldoCuentaKey),

    Anio             smallint NOT NULL,
    Mes              tinyint  NOT NULL,
    Periodo          int      NOT NULL,   -- yyyymm

    -- Moneda original de la cuenta
    SaldoInicial     decimal(18,2) NOT NULL,
    TotalCreditos    decimal(18,2) NOT NULL CONSTRAINT DF_FactSaldos_Cred DEFAULT (0),
    TotalDebitos     decimal(18,2) NOT NULL CONSTRAINT DF_FactSaldos_Deb  DEFAULT (0),
    SaldoFinal       decimal(18,2) NOT NULL,
    CantidadMovimientos int        NOT NULL CONSTRAINT DF_FactSaldos_Cant DEFAULT (0),

    -- Equivalente en CRC con el tipo de cambio de cierre del periodo
    TipoCambioCierre decimal(18,4) NOT NULL CONSTRAINT DF_FactSaldos_TC DEFAULT (1),
    SaldoInicialCRC  decimal(18,2) NULL,
    SaldoFinalCRC    decimal(18,2) NOT NULL,

    FechaCarga       datetime2(3) NOT NULL CONSTRAINT DF_FactSaldos_FechaCarga DEFAULT (SYSDATETIME()),
    FechaActualizacion datetime2(3) NULL,
    IdEjecucion      int          NULL,

    CONSTRAINT CK_FactSaldos_Mes   CHECK (Mes BETWEEN 1 AND 12),
    CONSTRAINT CK_FactSaldos_TC    CHECK (TipoCambioCierre > 0),
    CONSTRAINT CK_FactSaldos_Final CHECK (SaldoFinal = SaldoInicial + TotalCreditos - TotalDebitos),
    CONSTRAINT UQ_FactSaldos_CuentaPeriodo UNIQUE (CuentaKey, Periodo)
);
GO

/* ===== Indices de consulta ===== */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactTrx_Fecha')
    CREATE INDEX IX_FactTrx_Fecha    ON gold.FactTransacciones (FechaKey);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactTrx_Cuenta')
    CREATE INDEX IX_FactTrx_Cuenta   ON gold.FactTransacciones (CuentaKey, FechaKey);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactTrx_Sucursal')
    CREATE INDEX IX_FactTrx_Sucursal ON gold.FactTransacciones (SucursalKey);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactTrx_Tipo')
    CREATE INDEX IX_FactTrx_Tipo     ON gold.FactTransacciones (TipoTransaccionKey);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactTrx_IdRegistroOrigen')
    CREATE INDEX IX_FactTrx_IdRegistroOrigen ON gold.FactTransacciones (IdRegistroOrigen);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactSaldos_Fecha')
    CREATE INDEX IX_FactSaldos_Fecha ON gold.FactSaldosConsolidados (FechaKey);
GO
