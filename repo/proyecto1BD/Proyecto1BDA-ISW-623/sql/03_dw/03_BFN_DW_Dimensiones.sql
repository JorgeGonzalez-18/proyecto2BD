/* BFN_DW - Data Warehouse: dimensiones */
IF DB_ID('BFN_DW') IS NULL
    CREATE DATABASE BFN_DW;
GO
USE BFN_DW;
GO

/* ===== DimFecha ===== */
IF OBJECT_ID('dbo.DimFecha') IS NULL
CREATE TABLE dbo.DimFecha (
    FechaKey     int         NOT NULL PRIMARY KEY,   -- yyyymmdd
    Fecha        date        NOT NULL UNIQUE,
    Anio         smallint    NOT NULL,
    Trimestre    tinyint     NOT NULL,
    Mes          tinyint     NOT NULL,
    NombreMes    varchar(15) NOT NULL,
    Dia          tinyint     NOT NULL,
    DiaSemana    tinyint     NOT NULL,
    NombreDia    varchar(15) NOT NULL,
    EsFinDeMes   bit         NOT NULL DEFAULT 0
);
GO

/* ===== DimMoneda ===== */
IF OBJECT_ID('dbo.DimMoneda') IS NULL
CREATE TABLE dbo.DimMoneda (
    MonedaKey   int IDENTITY(1,1) PRIMARY KEY,
    IdMoneda    int         NOT NULL UNIQUE,
    CodigoISO   char(3)     NOT NULL,
    Nombre      varchar(40) NOT NULL,
    EsBase      bit         NOT NULL DEFAULT 0,
    FechaCarga  datetime2   NOT NULL DEFAULT SYSDATETIME()
);
GO

/* ===== DimSucursal ===== */
IF OBJECT_ID('dbo.DimSucursal') IS NULL
CREATE TABLE dbo.DimSucursal (
    SucursalKey    int IDENTITY(1,1) PRIMARY KEY,
    CodigoSucursal varchar(10)  NOT NULL UNIQUE,
    IdSucursal     int          NULL,
    Nombre         varchar(150) NOT NULL,
    Provincia      varchar(100) NULL,
    Canton         varchar(100) NULL,
    Estado         char(1)      NULL,
    FechaCarga     datetime2    NOT NULL DEFAULT SYSDATETIME()
);
GO

/* ===== DimTipoTransaccion ===== */
IF OBJECT_ID('dbo.DimTipoTransaccion') IS NULL
CREATE TABLE dbo.DimTipoTransaccion (
    TipoTransaccionKey int IDENTITY(1,1) PRIMARY KEY,
    IdTipoTransaccion  int         NOT NULL UNIQUE,
    Codigo             varchar(20) NOT NULL,
    Nombre             varchar(50) NOT NULL,
    RequiereDestino    bit         NOT NULL DEFAULT 0,
    NaturalezaOrigen   char(1)     NULL,   -- D / C
    NaturalezaDestino  char(1)     NULL,
    FechaCarga         datetime2   NOT NULL DEFAULT SYSDATETIME()
);
GO

/* ===== DimCliente ===== */
IF OBJECT_ID('dbo.DimCliente') IS NULL
CREATE TABLE dbo.DimCliente (
    ClienteKey      int IDENTITY(1,1) PRIMARY KEY,
    IdCliente       int          NOT NULL UNIQUE,
    Identificacion  varchar(20)  NULL,
    Nombre          varchar(60)  NOT NULL,
    Apellido        varchar(60)  NULL,
    Correo          varchar(120) NULL,
    Telefono        varchar(20)  NULL,
    FechaNacimiento date         NULL,
    FechaRegistro   datetime2    NULL,
    Estado          char(1)      NULL,
    FechaCarga      datetime2    NOT NULL DEFAULT SYSDATETIME()
);
GO

/* ===== DimCuenta ===== */
IF OBJECT_ID('dbo.DimCuenta') IS NULL
CREATE TABLE dbo.DimCuenta (
    CuentaKey     int IDENTITY(1,1) PRIMARY KEY,
    IdCuenta      bigint      NOT NULL UNIQUE,
    NumeroCuenta  varchar(24) NULL,
    ClienteKey    int         NOT NULL REFERENCES dbo.DimCliente(ClienteKey),
    SucursalKey   int         NOT NULL REFERENCES dbo.DimSucursal(SucursalKey),
    MonedaKey     int         NOT NULL REFERENCES dbo.DimMoneda(MonedaKey),
    TipoCuenta    varchar(20) NULL,
    FechaApertura date        NULL,
    Estado        char(1)     NULL,
    FechaCarga    datetime2   NOT NULL DEFAULT SYSDATETIME()
);
GO

/* ===== DimSaldoCuenta ===== */
IF OBJECT_ID('dbo.DimSaldoCuenta') IS NULL
CREATE TABLE dbo.DimSaldoCuenta (
    SaldoCuentaKey    int IDENTITY(1,1) PRIMARY KEY,
    IdSaldoInicial    bigint        NOT NULL UNIQUE,
    CuentaKey         int           NOT NULL REFERENCES dbo.DimCuenta(CuentaKey),
    FechaSaldoInicial date          NOT NULL,
    SaldoInicial      decimal(18,2) NOT NULL,
    MonedaKey         int           NOT NULL REFERENCES dbo.DimMoneda(MonedaKey),
    FechaCarga        datetime2     NOT NULL DEFAULT SYSDATETIME()
);
GO

/* ===== Miembros "No definido" (-1) para lookups sin coincidencia ===== */
SET IDENTITY_INSERT dbo.DimMoneda ON;
INSERT INTO dbo.DimMoneda (MonedaKey, IdMoneda, CodigoISO, Nombre, EsBase)
SELECT -1, -1, 'N/D', 'No definido', 0
WHERE NOT EXISTS (SELECT 1 FROM dbo.DimMoneda WHERE MonedaKey = -1);
SET IDENTITY_INSERT dbo.DimMoneda OFF;

SET IDENTITY_INSERT dbo.DimSucursal ON;
INSERT INTO dbo.DimSucursal (SucursalKey, CodigoSucursal, IdSucursal, Nombre)
SELECT -1, 'N/D', -1, 'No definido'
WHERE NOT EXISTS (SELECT 1 FROM dbo.DimSucursal WHERE SucursalKey = -1);
SET IDENTITY_INSERT dbo.DimSucursal OFF;

SET IDENTITY_INSERT dbo.DimTipoTransaccion ON;
INSERT INTO dbo.DimTipoTransaccion (TipoTransaccionKey, IdTipoTransaccion, Codigo, Nombre)
SELECT -1, -1, 'N/D', 'No definido'
WHERE NOT EXISTS (SELECT 1 FROM dbo.DimTipoTransaccion WHERE TipoTransaccionKey = -1);
SET IDENTITY_INSERT dbo.DimTipoTransaccion OFF;

SET IDENTITY_INSERT dbo.DimCliente ON;
INSERT INTO dbo.DimCliente (ClienteKey, IdCliente, Nombre)
SELECT -1, -1, 'No definido'
WHERE NOT EXISTS (SELECT 1 FROM dbo.DimCliente WHERE ClienteKey = -1);
SET IDENTITY_INSERT dbo.DimCliente OFF;

SET IDENTITY_INSERT dbo.DimCuenta ON;
INSERT INTO dbo.DimCuenta (CuentaKey, IdCuenta, ClienteKey, SucursalKey, MonedaKey)
SELECT -1, -1, -1, -1, -1
WHERE NOT EXISTS (SELECT 1 FROM dbo.DimCuenta WHERE CuentaKey = -1);
SET IDENTITY_INSERT dbo.DimCuenta OFF;
GO

