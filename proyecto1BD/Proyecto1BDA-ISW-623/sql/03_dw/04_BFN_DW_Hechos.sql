/* BFN_DW - Data Warehouse: tablas de hechos */
USE BFN_DW;
GO

/* ===== FactTransacciones =====
   Grano: un movimiento por fila.
   Una transferencia genera 2 filas: 'E' (envia, cuenta origen)
   y 'R' (recibe, cuenta destino). El resto de tipos usa 'N'. */
IF OBJECT_ID('dbo.FactTransacciones') IS NULL
CREATE TABLE dbo.FactTransacciones (
    TransaccionKey      bigint IDENTITY(1,1) PRIMARY KEY,

    -- Llaves a dimensiones
    FechaKey            int NOT NULL REFERENCES dbo.DimFecha(FechaKey),
    CuentaKey           int NOT NULL REFERENCES dbo.DimCuenta(CuentaKey),
    ClienteKey          int NOT NULL REFERENCES dbo.DimCliente(ClienteKey),
    SucursalKey         int NOT NULL REFERENCES dbo.DimSucursal(SucursalKey),
    TipoTransaccionKey  int NOT NULL REFERENCES dbo.DimTipoTransaccion(TipoTransaccionKey),
    MonedaKey           int NOT NULL REFERENCES dbo.DimMoneda(MonedaKey),

    -- Llaves de negocio (para evitar duplicados)
    IdTransaccion       bigint      NOT NULL,
    IdRegistroOrigen    bigint      NULL,
    TipoMovimiento      char(1)     NOT NULL,   -- N normal / E envia / R recibe
    Naturaleza          char(1)     NULL,       -- D debito / C credito
    NumeroReferencia    varchar(40) NULL,
    Descripcion         varchar(200) NULL,
    Estado              char(1)     NOT NULL,

    -- Montos: moneda original y equivalente en CRC
    MontoOriginal       decimal(18,2) NOT NULL,
    TipoCambioAplicado  decimal(18,4) NOT NULL DEFAULT 1,
    MontoCRC            decimal(18,2) NOT NULL,

    FechaCarga          datetime2 NOT NULL DEFAULT SYSDATETIME(),
    IdEjecucion         int       NULL,

    CONSTRAINT CK_FactTrans_TipoMov CHECK (TipoMovimiento IN ('N','E','R')),
    CONSTRAINT UQ_FactTrans_Negocio UNIQUE (IdTransaccion, TipoMovimiento)
);
GO

/* ===== FactSaldosConsolidados =====
   Grano: una fila por cuenta y por periodo (mes). */
IF OBJECT_ID('dbo.FactSaldosConsolidados') IS NULL
CREATE TABLE dbo.FactSaldosConsolidados (
    SaldoConsolidadoKey bigint IDENTITY(1,1) PRIMARY KEY,

    CuentaKey       int NOT NULL REFERENCES dbo.DimCuenta(CuentaKey),
    FechaKey        int NOT NULL REFERENCES dbo.DimFecha(FechaKey),   -- ultimo dia del periodo
    MonedaKey       int NOT NULL REFERENCES dbo.DimMoneda(MonedaKey),
    SaldoCuentaKey  int NULL     REFERENCES dbo.DimSaldoCuenta(SaldoCuentaKey),

    Anio            smallint NOT NULL,
    Mes             tinyint  NOT NULL,

    -- Moneda original de la cuenta
    SaldoInicial    decimal(18,2) NOT NULL,
    TotalCreditos   decimal(18,2) NOT NULL DEFAULT 0,
    TotalDebitos    decimal(18,2) NOT NULL DEFAULT 0,
    SaldoFinal      decimal(18,2) NOT NULL,

    -- Equivalente en CRC con el tipo de cambio de cierre del periodo
    TipoCambioCierre decimal(18,4) NOT NULL DEFAULT 1,
    SaldoFinalCRC    decimal(18,2) NOT NULL,

    FechaCarga      datetime2 NOT NULL DEFAULT SYSDATETIME(),
    IdEjecucion     int       NULL,

    CONSTRAINT UQ_FactSaldos_CuentaPeriodo UNIQUE (CuentaKey, FechaKey)
);
GO

/* ===== Indices sobre llaves foraneas de consulta frecuente ===== */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactTrans_Fecha')
    CREATE INDEX IX_FactTrans_Fecha  ON dbo.FactTransacciones (FechaKey);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactTrans_Cuenta')
    CREATE INDEX IX_FactTrans_Cuenta ON dbo.FactTransacciones (CuentaKey, FechaKey);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactTrans_Sucursal')
    CREATE INDEX IX_FactTrans_Sucursal ON dbo.FactTransacciones (SucursalKey);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactTrans_Tipo')
    CREATE INDEX IX_FactTrans_Tipo   ON dbo.FactTransacciones (TipoTransaccionKey);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactSaldos_Fecha')
    CREATE INDEX IX_FactSaldos_Fecha ON dbo.FactSaldosConsolidados (FechaKey);
GO

