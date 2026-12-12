/* BFN_Stage - Area de preparacion (destino de ETL 01) */
IF DB_ID('BFN_Stage') IS NULL
    CREATE DATABASE BFN_Stage;
GO
USE BFN_Stage;
GO

/* ===== Fuente SQL Server: BFN_Operacional ===== */
IF OBJECT_ID('dbo.Stg_Cliente') IS NULL
CREATE TABLE dbo.Stg_Cliente (
    IdCliente       int          NULL,
    Identificacion  varchar(20)  NULL,
    Nombre          varchar(60)  NULL,
    Apellido        varchar(60)  NULL,
    Correo          varchar(120) NULL,
    Telefono        varchar(20)  NULL,
    FechaNacimiento date         NULL,
    FechaRegistro   datetime2    NULL,
    Estado          char(1)      NULL,
    FechaCarga      datetime2    NOT NULL DEFAULT SYSDATETIME(),
    IdEjecucion     int          NULL
);
GO

IF OBJECT_ID('dbo.Stg_Cuenta') IS NULL
CREATE TABLE dbo.Stg_Cuenta (
    IdCuenta       bigint      NULL,
    NumeroCuenta   varchar(24) NULL,
    IdCliente      int         NULL,
    CodigoSucursal varchar(10) NULL,
    IdMoneda       int         NULL,
    TipoCuenta     varchar(20) NULL,
    FechaApertura  date        NULL,
    Estado         char(1)     NULL,
    FechaCarga     datetime2   NOT NULL DEFAULT SYSDATETIME(),
    IdEjecucion    int         NULL
);
GO

IF OBJECT_ID('dbo.Stg_Moneda') IS NULL
CREATE TABLE dbo.Stg_Moneda (
    IdMoneda    int         NULL,
    CodigoISO   char(3)     NULL,
    Nombre      varchar(40) NULL,
    EsBase      bit         NULL,
    FechaCarga  datetime2   NOT NULL DEFAULT SYSDATETIME(),
    IdEjecucion int         NULL
);
GO

IF OBJECT_ID('dbo.Stg_SaldoInicialCuenta') IS NULL
CREATE TABLE dbo.Stg_SaldoInicialCuenta (
    IdSaldoInicial    bigint        NULL,
    IdCuenta          bigint        NULL,
    FechaSaldoInicial date          NULL,
    SaldoInicial      decimal(18,2) NULL,
    IdMoneda          int           NULL,
    FechaCarga        datetime2     NOT NULL DEFAULT SYSDATETIME(),
    IdEjecucion       int           NULL
);
GO

IF OBJECT_ID('dbo.Stg_TipoTransaccion') IS NULL
CREATE TABLE dbo.Stg_TipoTransaccion (
    IdTipoTransaccion  int         NULL,
    Codigo             varchar(20) NULL,
    Nombre             varchar(50) NULL,
    RequiereDestino    bit         NULL,
    NaturalezaOrigen   char(1)     NULL,
    NaturalezaDestino  char(1)     NULL,
    FechaCarga         datetime2   NOT NULL DEFAULT SYSDATETIME(),
    IdEjecucion        int         NULL
);
GO

IF OBJECT_ID('dbo.Stg_Transaccion') IS NULL
CREATE TABLE dbo.Stg_Transaccion (
    IdRegistroOrigen  bigint        NULL,
    IdTransaccion     bigint        NULL,
    IdCuentaOrigen    bigint        NULL,
    IdCuentaDestino   bigint        NULL,
    CodigoSucursal    varchar(10)   NULL,
    IdTipoTransaccion int           NULL,
    IdMoneda          int           NULL,
    FechaTransaccion  varchar(30)   NULL,
    FechaRegistro     datetime2     NULL,
    Monto             decimal(18,2) NULL,
    Descripcion       varchar(200)  NULL,
    NumeroReferencia  varchar(40)   NULL,
    Estado            char(1)       NULL,
    FechaCarga        datetime2     NOT NULL DEFAULT SYSDATETIME(),
    IdEjecucion       int           NULL
);
GO

/* ===== Fuente CSV: 02_TipoCambio.csv ===== */
IF OBJECT_ID('dbo.Stg_TipoCambio') IS NULL
CREATE TABLE dbo.Stg_TipoCambio (
    FechaTipoCambio varchar(20)  NULL,
    CodigoMoneda    varchar(10)  NULL,
    TipoCambioCRC   varchar(30)  NULL,
    Fuente          varchar(100) NULL,
    Referencia      varchar(100) NULL,
    FechaCarga      datetime2    NOT NULL DEFAULT SYSDATETIME(),
    IdEjecucion     int          NULL
);
GO

/* ===== Fuente Excel: 03_Sucursales.xlsx ===== */
IF OBJECT_ID('dbo.Stg_Sucursal_Excel') IS NULL
CREATE TABLE dbo.Stg_Sucursal_Excel (
    IdSucursal     varchar(20)  NULL,
    CodigoSucursal varchar(20)  NULL,
    Nombre         varchar(150) NULL,
    Provincia      varchar(100) NULL,
    Canton         varchar(100) NULL,
    Estado         varchar(10)  NULL,
    FechaCarga     datetime2    NOT NULL DEFAULT SYSDATETIME(),
    IdEjecucion    int          NULL
);
GO