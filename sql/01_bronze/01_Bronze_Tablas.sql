/* =====================================================================
   Parte 1 - Capa Bronze: tablas
   Copia cruda de las fuentes. Reglas de diseno:
   - Todas las columnas de negocio aceptan NULL y conservan el tipo/forma
     del origen (los archivos se guardan como texto). No se limpia nada.
   - Cada fila lleva metadatos de ingesta:
       IdIngesta    : identity, sirve como watermark para Silver
       IdEjecucion  : ctl.Auditoria que la cargo
       FechaIngesta : momento de la carga
       Origen       : fuente (BFN_Operacional / 02_TipoCambio.csv / ...)
   - Transacciones y saldos iniciales: append incremental por watermark
     (ctl.Watermark capa 'bronze').
   - Maestros y archivos: se recomienda recarga completa por ejecucion
     (snapshot); Silver toma la version mas reciente por llave.
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ===================== Fuente: BFN_Operacional ===================== */
IF OBJECT_ID('bronze.Cliente') IS NULL
CREATE TABLE bronze.Cliente (
    IdIngesta       bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_bronze_Cliente PRIMARY KEY,
    IdCliente       int          NULL,
    Identificacion  varchar(20)  NULL,
    Nombre          varchar(60)  NULL,
    Apellido        varchar(60)  NULL,
    Correo          varchar(120) NULL,
    Telefono        varchar(20)  NULL,
    FechaNacimiento date         NULL,
    FechaRegistro   datetime2    NULL,
    Estado          char(1)      NULL,
    IdEjecucion     int          NULL,
    FechaIngesta    datetime2(3) NOT NULL CONSTRAINT DF_bronze_Cliente_Fecha DEFAULT (SYSDATETIME()),
    Origen          varchar(100) NOT NULL CONSTRAINT DF_bronze_Cliente_Origen DEFAULT ('BFN_Operacional.dbo.Cliente')
);
GO

IF OBJECT_ID('bronze.Cuenta') IS NULL
CREATE TABLE bronze.Cuenta (
    IdIngesta      bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_bronze_Cuenta PRIMARY KEY,
    IdCuenta       bigint      NULL,
    NumeroCuenta   varchar(24) NULL,
    IdCliente      int         NULL,
    CodigoSucursal varchar(10) NULL,
    IdMoneda       int         NULL,
    TipoCuenta     varchar(20) NULL,
    FechaApertura  date        NULL,
    Estado         char(1)     NULL,
    IdEjecucion    int          NULL,
    FechaIngesta   datetime2(3) NOT NULL CONSTRAINT DF_bronze_Cuenta_Fecha DEFAULT (SYSDATETIME()),
    Origen         varchar(100) NOT NULL CONSTRAINT DF_bronze_Cuenta_Origen DEFAULT ('BFN_Operacional.dbo.Cuenta')
);
GO

IF OBJECT_ID('bronze.Moneda') IS NULL
CREATE TABLE bronze.Moneda (
    IdIngesta    bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_bronze_Moneda PRIMARY KEY,
    IdMoneda     int         NULL,
    CodigoISO    char(3)     NULL,
    Nombre       varchar(40) NULL,
    EsBase       bit         NULL,
    IdEjecucion  int          NULL,
    FechaIngesta datetime2(3) NOT NULL CONSTRAINT DF_bronze_Moneda_Fecha DEFAULT (SYSDATETIME()),
    Origen       varchar(100) NOT NULL CONSTRAINT DF_bronze_Moneda_Origen DEFAULT ('BFN_Operacional.dbo.Moneda')
);
GO

IF OBJECT_ID('bronze.TipoTransaccion') IS NULL
CREATE TABLE bronze.TipoTransaccion (
    IdIngesta          bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_bronze_TipoTransaccion PRIMARY KEY,
    IdTipoTransaccion  int         NULL,
    Codigo             varchar(20) NULL,
    Nombre             varchar(50) NULL,
    RequiereDestino    bit         NULL,
    NaturalezaOrigen   char(1)     NULL,
    NaturalezaDestino  char(1)     NULL,
    IdEjecucion        int          NULL,
    FechaIngesta       datetime2(3) NOT NULL CONSTRAINT DF_bronze_TipoTrx_Fecha DEFAULT (SYSDATETIME()),
    Origen             varchar(100) NOT NULL CONSTRAINT DF_bronze_TipoTrx_Origen DEFAULT ('BFN_Operacional.dbo.TipoTransaccion')
);
GO

IF OBJECT_ID('bronze.SaldoInicialCuenta') IS NULL
CREATE TABLE bronze.SaldoInicialCuenta (
    IdIngesta         bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_bronze_SaldoInicial PRIMARY KEY,
    IdSaldoInicial    bigint        NULL,
    IdCuenta          bigint        NULL,
    FechaSaldoInicial date          NULL,
    SaldoInicial      decimal(18,2) NULL,
    IdMoneda          int           NULL,
    IdEjecucion       int           NULL,
    FechaIngesta      datetime2(3)  NOT NULL CONSTRAINT DF_bronze_SaldoIni_Fecha DEFAULT (SYSDATETIME()),
    Origen            varchar(100)  NOT NULL CONSTRAINT DF_bronze_SaldoIni_Origen DEFAULT ('BFN_Operacional.dbo.SaldoInicialCuenta')
);
GO

/* FechaTransaccion se guarda como texto: en el origen viene con formatos
   mezclados y se normaliza en Silver. El watermark de Bronze usa
   IdRegistroOrigen (IdTransaccion puede venir nulo o duplicado). */
IF OBJECT_ID('bronze.Transaccion') IS NULL
CREATE TABLE bronze.Transaccion (
    IdIngesta         bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_bronze_Transaccion PRIMARY KEY,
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
    IdEjecucion       int           NULL,
    FechaIngesta      datetime2(3)  NOT NULL CONSTRAINT DF_bronze_Trx_Fecha DEFAULT (SYSDATETIME()),
    Origen            varchar(100)  NOT NULL CONSTRAINT DF_bronze_Trx_Origen DEFAULT ('BFN_Operacional.dbo.Transaccion')
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_bronze_Trx_IdRegistroOrigen')
    CREATE INDEX IX_bronze_Trx_IdRegistroOrigen ON bronze.Transaccion (IdRegistroOrigen);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_bronze_Trx_IdTransaccion')
    CREATE INDEX IX_bronze_Trx_IdTransaccion ON bronze.Transaccion (IdTransaccion);
GO

/* ===================== Fuente: 02_TipoCambio.csv =====================
   Separador ';'. Todo como texto, tal cual viene del archivo.          */
IF OBJECT_ID('bronze.TipoCambio') IS NULL
CREATE TABLE bronze.TipoCambio (
    IdIngesta       bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_bronze_TipoCambio PRIMARY KEY,
    FechaTipoCambio varchar(30)  NULL,
    CodigoMoneda    varchar(10)  NULL,
    TipoCambioCRC   varchar(30)  NULL,
    Fuente          varchar(100) NULL,
    Referencia      varchar(100) NULL,
    IdEjecucion     int          NULL,
    FechaIngesta    datetime2(3) NOT NULL CONSTRAINT DF_bronze_TC_Fecha DEFAULT (SYSDATETIME()),
    Origen          varchar(100) NOT NULL CONSTRAINT DF_bronze_TC_Origen DEFAULT ('02_TipoCambio.csv')
);
GO

/* Tabla de aterrizaje para BULK INSERT (mismas columnas que el CSV, en orden).
   BULK INSERT no permite omitir columnas, por eso se carga aqui y luego
   se copia a bronze.TipoCambio con los metadatos de ingesta.            */
IF OBJECT_ID('bronze.TipoCambio_Archivo') IS NULL
CREATE TABLE bronze.TipoCambio_Archivo (
    FechaTipoCambio varchar(30)  NULL,
    CodigoMoneda    varchar(10)  NULL,
    TipoCambioCRC   varchar(30)  NULL,
    Fuente          varchar(100) NULL,
    Referencia      varchar(100) NULL
);
GO

/* ===================== Fuente: 03_Sucursales.xlsx ===================== */
IF OBJECT_ID('bronze.Sucursal') IS NULL
CREATE TABLE bronze.Sucursal (
    IdIngesta      bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_bronze_Sucursal PRIMARY KEY,
    IdSucursal     varchar(20)  NULL,
    CodigoSucursal varchar(20)  NULL,
    Nombre         varchar(150) NULL,
    Provincia      varchar(100) NULL,
    Canton         varchar(100) NULL,
    Estado         varchar(10)  NULL,
    IdEjecucion    int          NULL,
    FechaIngesta   datetime2(3) NOT NULL CONSTRAINT DF_bronze_Suc_Fecha DEFAULT (SYSDATETIME()),
    Origen         varchar(100) NOT NULL CONSTRAINT DF_bronze_Suc_Origen DEFAULT ('03_Sucursales.xlsx')
);
GO

/* Aterrizaje del Excel (via OPENROWSET/ACE o el .xlsx exportado a CSV). */
IF OBJECT_ID('bronze.Sucursal_Archivo') IS NULL
CREATE TABLE bronze.Sucursal_Archivo (
    IdSucursal     varchar(20)  NULL,
    CodigoSucursal varchar(20)  NULL,
    Nombre         varchar(150) NULL,
    Provincia      varchar(100) NULL,
    Canton         varchar(100) NULL,
    Estado         varchar(10)  NULL
);
GO
