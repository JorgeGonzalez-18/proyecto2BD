/* =====================================================================
   Parte 1 - Capa Gold: dimensiones
   7 dimensiones: Fecha, Moneda, Sucursal, TipoTransaccion, Cliente,
   Cuenta y SaldoCuenta.
   - Llave sustituta (...Key) + llave de negocio UNIQUE: la carga
     idempotente (MERGE) no puede duplicar.
   - Miembro -1 "No definido" en todas excepto DimFecha.
   - La carga la implementa la Parte 3 (gold_dim_*).
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ===== DimFecha (FechaKey = yyyymmdd) ===== */
IF OBJECT_ID('gold.DimFecha') IS NULL
CREATE TABLE gold.DimFecha (
    FechaKey      int         NOT NULL CONSTRAINT PK_DimFecha PRIMARY KEY,
    Fecha         date        NOT NULL CONSTRAINT UQ_DimFecha_Fecha UNIQUE,
    Anio          smallint    NOT NULL,
    Trimestre     tinyint     NOT NULL,
    Mes           tinyint     NOT NULL,
    NombreMes     varchar(15) NOT NULL,
    Periodo       int         NOT NULL,   -- yyyymm
    Dia           tinyint     NOT NULL,
    DiaSemana     tinyint     NOT NULL,   -- 1 = lunes ... 7 = domingo
    NombreDia     varchar(15) NOT NULL,
    EsFinDeSemana bit         NOT NULL CONSTRAINT DF_DimFecha_FinSemana DEFAULT (0),
    EsFinDeMes    bit         NOT NULL CONSTRAINT DF_DimFecha_FinMes DEFAULT (0)
);
GO

/* ===== DimMoneda ===== */
IF OBJECT_ID('gold.DimMoneda') IS NULL
CREATE TABLE gold.DimMoneda (
    MonedaKey   int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimMoneda PRIMARY KEY,
    IdMoneda    int          NOT NULL CONSTRAINT UQ_DimMoneda_Negocio UNIQUE,
    CodigoISO   char(3)      NOT NULL,
    Nombre      varchar(40)  NOT NULL,
    EsBase      bit          NOT NULL CONSTRAINT DF_DimMoneda_EsBase DEFAULT (0),
    FechaCarga  datetime2(3) NOT NULL CONSTRAINT DF_DimMoneda_FechaCarga DEFAULT (SYSDATETIME()),
    FechaActualizacion datetime2(3) NULL,
    IdEjecucion int          NULL
);
GO

/* ===== DimSucursal ===== */
IF OBJECT_ID('gold.DimSucursal') IS NULL
CREATE TABLE gold.DimSucursal (
    SucursalKey    int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimSucursal PRIMARY KEY,
    CodigoSucursal varchar(10)  NOT NULL CONSTRAINT UQ_DimSucursal_Negocio UNIQUE,
    IdSucursal     int          NULL,
    Nombre         varchar(150) NOT NULL,
    Provincia      varchar(100) NULL,
    Canton         varchar(100) NULL,
    Estado         char(1)      NULL,
    FechaCarga     datetime2(3) NOT NULL CONSTRAINT DF_DimSucursal_FechaCarga DEFAULT (SYSDATETIME()),
    FechaActualizacion datetime2(3) NULL,
    IdEjecucion    int          NULL
);
GO

/* ===== DimTipoTransaccion ===== */
IF OBJECT_ID('gold.DimTipoTransaccion') IS NULL
CREATE TABLE gold.DimTipoTransaccion (
    TipoTransaccionKey int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimTipoTransaccion PRIMARY KEY,
    IdTipoTransaccion  int          NOT NULL CONSTRAINT UQ_DimTipoTrx_Negocio UNIQUE,
    Codigo             varchar(20)  NOT NULL,
    Nombre             varchar(50)  NOT NULL,
    RequiereDestino    bit          NOT NULL CONSTRAINT DF_DimTipoTrx_ReqDest DEFAULT (0),
    NaturalezaOrigen   char(1)      NULL,   -- D / C sobre la cuenta origen
    NaturalezaDestino  char(1)      NULL,   -- D / C sobre la cuenta destino
    FechaCarga         datetime2(3) NOT NULL CONSTRAINT DF_DimTipoTrx_FechaCarga DEFAULT (SYSDATETIME()),
    FechaActualizacion datetime2(3) NULL,
    IdEjecucion        int          NULL
);
GO

/* ===== DimCliente ===== */
IF OBJECT_ID('gold.DimCliente') IS NULL
CREATE TABLE gold.DimCliente (
    ClienteKey      int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCliente PRIMARY KEY,
    IdCliente       int          NOT NULL CONSTRAINT UQ_DimCliente_Negocio UNIQUE,
    Identificacion  varchar(20)  NULL,
    Nombre          varchar(60)  NOT NULL,
    Apellido        varchar(60)  NULL,
    NombreCompleto  AS (CONCAT(Nombre, CASE WHEN Apellido IS NULL THEN '' ELSE ' ' + Apellido END)),
    Correo          varchar(120) NULL,
    Telefono        varchar(20)  NULL,
    FechaNacimiento date         NULL,
    FechaRegistro   datetime2    NULL,
    Estado          char(1)      NULL,
    FechaCarga      datetime2(3) NOT NULL CONSTRAINT DF_DimCliente_FechaCarga DEFAULT (SYSDATETIME()),
    FechaActualizacion datetime2(3) NULL,
    IdEjecucion     int          NULL
);
GO

/* ===== DimCuenta ===== */
IF OBJECT_ID('gold.DimCuenta') IS NULL
CREATE TABLE gold.DimCuenta (
    CuentaKey     int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCuenta PRIMARY KEY,
    IdCuenta      bigint      NOT NULL CONSTRAINT UQ_DimCuenta_Negocio UNIQUE,
    NumeroCuenta  varchar(24) NULL,
    ClienteKey    int         NOT NULL CONSTRAINT FK_DimCuenta_Cliente  REFERENCES gold.DimCliente (ClienteKey),
    SucursalKey   int         NOT NULL CONSTRAINT FK_DimCuenta_Sucursal REFERENCES gold.DimSucursal (SucursalKey),
    MonedaKey     int         NOT NULL CONSTRAINT FK_DimCuenta_Moneda   REFERENCES gold.DimMoneda (MonedaKey),
    TipoCuenta    varchar(20) NULL,
    FechaApertura date        NULL,
    Estado        char(1)     NULL,
    FechaCarga    datetime2(3) NOT NULL CONSTRAINT DF_DimCuenta_FechaCarga DEFAULT (SYSDATETIME()),
    FechaActualizacion datetime2(3) NULL,
    IdEjecucion   int         NULL
);
GO

/* ===== DimSaldoCuenta (saldo inicial de referencia de cada cuenta) ===== */
IF OBJECT_ID('gold.DimSaldoCuenta') IS NULL
CREATE TABLE gold.DimSaldoCuenta (
    SaldoCuentaKey    int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimSaldoCuenta PRIMARY KEY,
    IdSaldoInicial    bigint        NOT NULL CONSTRAINT UQ_DimSaldoCuenta_Negocio UNIQUE,
    CuentaKey         int           NOT NULL CONSTRAINT FK_DimSaldoCuenta_Cuenta REFERENCES gold.DimCuenta (CuentaKey),
    FechaSaldoInicial date          NOT NULL,
    SaldoInicial      decimal(18,2) NOT NULL,
    MonedaKey         int           NOT NULL CONSTRAINT FK_DimSaldoCuenta_Moneda REFERENCES gold.DimMoneda (MonedaKey),
    FechaCarga        datetime2(3)  NOT NULL CONSTRAINT DF_DimSaldoCuenta_FechaCarga DEFAULT (SYSDATETIME()),
    FechaActualizacion datetime2(3) NULL,
    IdEjecucion       int           NULL
);
GO

/* ===== Miembros "No definido" (-1) ===== */
SET IDENTITY_INSERT gold.DimMoneda ON;
INSERT INTO gold.DimMoneda (MonedaKey, IdMoneda, CodigoISO, Nombre, EsBase)
SELECT -1, -1, 'N/D', 'No definido', 0
WHERE NOT EXISTS (SELECT 1 FROM gold.DimMoneda WHERE MonedaKey = -1);
SET IDENTITY_INSERT gold.DimMoneda OFF;

SET IDENTITY_INSERT gold.DimSucursal ON;
INSERT INTO gold.DimSucursal (SucursalKey, CodigoSucursal, IdSucursal, Nombre)
SELECT -1, 'N/D', -1, 'No definido'
WHERE NOT EXISTS (SELECT 1 FROM gold.DimSucursal WHERE SucursalKey = -1);
SET IDENTITY_INSERT gold.DimSucursal OFF;

SET IDENTITY_INSERT gold.DimTipoTransaccion ON;
INSERT INTO gold.DimTipoTransaccion (TipoTransaccionKey, IdTipoTransaccion, Codigo, Nombre)
SELECT -1, -1, 'N/D', 'No definido'
WHERE NOT EXISTS (SELECT 1 FROM gold.DimTipoTransaccion WHERE TipoTransaccionKey = -1);
SET IDENTITY_INSERT gold.DimTipoTransaccion OFF;

SET IDENTITY_INSERT gold.DimCliente ON;
INSERT INTO gold.DimCliente (ClienteKey, IdCliente, Nombre)
SELECT -1, -1, 'No definido'
WHERE NOT EXISTS (SELECT 1 FROM gold.DimCliente WHERE ClienteKey = -1);
SET IDENTITY_INSERT gold.DimCliente OFF;

SET IDENTITY_INSERT gold.DimCuenta ON;
INSERT INTO gold.DimCuenta (CuentaKey, IdCuenta, NumeroCuenta, ClienteKey, SucursalKey, MonedaKey)
SELECT -1, -1, 'N/D', -1, -1, -1
WHERE NOT EXISTS (SELECT 1 FROM gold.DimCuenta WHERE CuentaKey = -1);
SET IDENTITY_INSERT gold.DimCuenta OFF;

SET IDENTITY_INSERT gold.DimSaldoCuenta ON;
INSERT INTO gold.DimSaldoCuenta (SaldoCuentaKey, IdSaldoInicial, CuentaKey, FechaSaldoInicial, SaldoInicial, MonedaKey)
SELECT -1, -1, -1, '1900-01-01', 0, -1
WHERE NOT EXISTS (SELECT 1 FROM gold.DimSaldoCuenta WHERE SaldoCuentaKey = -1);
SET IDENTITY_INSERT gold.DimSaldoCuenta OFF;
GO
