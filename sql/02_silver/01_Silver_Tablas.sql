/* =====================================================================
   Parte 1 - Capa Silver: tablas
   Datos limpios, tipados, homologados y sin duplicados.
   - PK = llave de negocio: una fila por entidad (carga por MERGE / upsert).
   - Solo entran filas que pasan las validaciones; las rechazadas van a
     ctl.Errores (Capa = 'silver') con su CodigoRegla.
   - Silver trabaja con llaves de negocio; las llaves sustitutas se
     resuelven al cargar Gold.
   - Columnas tecnicas: IdIngestaOrigen (fila de bronze que la origino),
     IdEjecucion y FechaActualizacion.
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ======================= Maestros y catalogos (Parte 3) ======================= */
IF OBJECT_ID('silver.Moneda') IS NULL
CREATE TABLE silver.Moneda (
    IdMoneda           int          NOT NULL CONSTRAINT PK_silver_Moneda PRIMARY KEY,
    CodigoISO          char(3)      NOT NULL CONSTRAINT UQ_silver_Moneda_ISO UNIQUE,
    Nombre             varchar(40)  NOT NULL,
    EsBase             bit          NOT NULL CONSTRAINT DF_silver_Moneda_EsBase DEFAULT (0),
    IdIngestaOrigen    bigint       NULL,
    IdEjecucion        int          NULL,
    FechaActualizacion datetime2(3) NOT NULL CONSTRAINT DF_silver_Moneda_Fecha DEFAULT (SYSDATETIME())
);
GO

IF OBJECT_ID('silver.TipoTransaccion') IS NULL
CREATE TABLE silver.TipoTransaccion (
    IdTipoTransaccion  int          NOT NULL CONSTRAINT PK_silver_TipoTransaccion PRIMARY KEY,
    Codigo             varchar(20)  NOT NULL,
    Nombre             varchar(50)  NOT NULL,
    RequiereDestino    bit          NOT NULL CONSTRAINT DF_silver_TipoTrx_ReqDest DEFAULT (0),
    NaturalezaOrigen   char(1)      NOT NULL,
    NaturalezaDestino  char(1)      NULL,
    IdIngestaOrigen    bigint       NULL,
    IdEjecucion        int          NULL,
    FechaActualizacion datetime2(3) NOT NULL CONSTRAINT DF_silver_TipoTrx_Fecha DEFAULT (SYSDATETIME()),
    CONSTRAINT CK_silver_TipoTrx_NatOrigen  CHECK (NaturalezaOrigen IN ('D','C')),
    CONSTRAINT CK_silver_TipoTrx_NatDestino CHECK (NaturalezaDestino IS NULL OR NaturalezaDestino IN ('D','C'))
);
GO

IF OBJECT_ID('silver.Sucursal') IS NULL
CREATE TABLE silver.Sucursal (
    CodigoSucursal     varchar(10)  NOT NULL CONSTRAINT PK_silver_Sucursal PRIMARY KEY,
    IdSucursal         int          NULL,
    Nombre             varchar(150) NOT NULL,
    Provincia          varchar(100) NULL,
    Canton             varchar(100) NULL,
    Estado             char(1)      NULL,
    IdIngestaOrigen    bigint       NULL,
    IdEjecucion        int          NULL,
    FechaActualizacion datetime2(3) NOT NULL CONSTRAINT DF_silver_Sucursal_Fecha DEFAULT (SYSDATETIME())
);
GO

IF OBJECT_ID('silver.Cliente') IS NULL
CREATE TABLE silver.Cliente (
    IdCliente          int          NOT NULL CONSTRAINT PK_silver_Cliente PRIMARY KEY,
    Identificacion     varchar(20)  NULL,
    Nombre             varchar(60)  NOT NULL,
    Apellido           varchar(60)  NULL,
    Correo             varchar(120) NULL,
    Telefono           varchar(20)  NULL,
    FechaNacimiento    date         NULL,
    FechaRegistro      datetime2    NULL,
    Estado             char(1)      NULL,
    IdIngestaOrigen    bigint       NULL,
    IdEjecucion        int          NULL,
    FechaActualizacion datetime2(3) NOT NULL CONSTRAINT DF_silver_Cliente_Fecha DEFAULT (SYSDATETIME())
);
GO

IF OBJECT_ID('silver.Cuenta') IS NULL
CREATE TABLE silver.Cuenta (
    IdCuenta           bigint       NOT NULL CONSTRAINT PK_silver_Cuenta PRIMARY KEY,
    NumeroCuenta       varchar(24)  NULL,
    IdCliente          int          NOT NULL,
    CodigoSucursal     varchar(10)  NOT NULL,
    IdMoneda           int          NOT NULL,
    TipoCuenta         varchar(20)  NULL,
    FechaApertura      date         NULL,
    Estado             char(1)      NULL,
    IdIngestaOrigen    bigint       NULL,
    IdEjecucion        int          NULL,
    FechaActualizacion datetime2(3) NOT NULL CONSTRAINT DF_silver_Cuenta_Fecha DEFAULT (SYSDATETIME())
);
GO

IF OBJECT_ID('silver.SaldoInicialCuenta') IS NULL
CREATE TABLE silver.SaldoInicialCuenta (
    IdSaldoInicial     bigint        NOT NULL CONSTRAINT PK_silver_SaldoInicial PRIMARY KEY,
    IdCuenta           bigint        NOT NULL,
    FechaSaldoInicial  date          NOT NULL,
    SaldoInicial       decimal(18,2) NOT NULL,
    IdMoneda           int           NOT NULL,
    IdIngestaOrigen    bigint        NULL,
    IdEjecucion        int           NULL,
    FechaActualizacion datetime2(3)  NOT NULL CONSTRAINT DF_silver_SaldoIni_Fecha DEFAULT (SYSDATETIME())
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_silver_SaldoIni_Cuenta')
    CREATE INDEX IX_silver_SaldoIni_Cuenta ON silver.SaldoInicialCuenta (IdCuenta, FechaSaldoInicial);
GO

/* Tipo de cambio diario a CRC (USD, EUR). CRC no se guarda: siempre es 1. */
IF OBJECT_ID('silver.TipoCambio') IS NULL
CREATE TABLE silver.TipoCambio (
    Fecha              date          NOT NULL,
    CodigoMoneda       char(3)       NOT NULL,
    TipoCambioCRC      decimal(18,4) NOT NULL,
    Fuente             varchar(100)  NULL,
    Referencia         varchar(100)  NULL,
    IdIngestaOrigen    bigint        NULL,
    IdEjecucion        int           NULL,
    FechaActualizacion datetime2(3)  NOT NULL CONSTRAINT DF_silver_TC_Fecha DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_silver_TipoCambio PRIMARY KEY (CodigoMoneda, Fecha),
    CONSTRAINT CK_silver_TC_Valor CHECK (TipoCambioCRC > 0)
);
GO

/* ======================= Transacciones (Parte 4) =======================
   Una fila por IdTransaccion (deduplicada), con fecha ya normalizada.
   TipoCambioCRC / MontoCRC: conversion a CRC con el TC del dia de la
   transaccion (1 para CRC). Nulos si aun no se resolvio el TC.          */
IF OBJECT_ID('silver.Transaccion') IS NULL
CREATE TABLE silver.Transaccion (
    IdTransaccion      bigint        NOT NULL CONSTRAINT PK_silver_Transaccion PRIMARY KEY,
    IdRegistroOrigen   bigint        NULL,
    IdCuentaOrigen     bigint        NOT NULL,
    IdCuentaDestino    bigint        NULL,
    CodigoSucursal     varchar(10)   NULL,
    IdTipoTransaccion  int           NOT NULL,
    IdMoneda           int           NOT NULL,
    FechaTransaccion   date          NOT NULL,
    FechaHoraTransaccion datetime2(0) NULL,
    FechaRegistro      datetime2     NULL,
    Monto              decimal(18,2) NOT NULL,
    Descripcion        varchar(200)  NULL,
    NumeroReferencia   varchar(40)   NULL,
    Estado             char(1)       NOT NULL,
    TipoCambioCRC      decimal(18,4) NULL,
    MontoCRC           decimal(18,2) NULL,
    IdIngestaOrigen    bigint        NULL,
    IdEjecucion        int           NULL,
    FechaActualizacion datetime2(3)  NOT NULL CONSTRAINT DF_silver_Trx_Fecha DEFAULT (SYSDATETIME()),
    CONSTRAINT CK_silver_Trx_Monto CHECK (Monto > 0),
    CONSTRAINT CK_silver_Trx_TC    CHECK (TipoCambioCRC IS NULL OR TipoCambioCRC > 0)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_silver_Trx_Fecha')
    CREATE INDEX IX_silver_Trx_Fecha ON silver.Transaccion (FechaTransaccion) INCLUDE (Estado);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_silver_Trx_CuentaOrigen')
    CREATE INDEX IX_silver_Trx_CuentaOrigen ON silver.Transaccion (IdCuentaOrigen, FechaTransaccion);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_silver_Trx_CuentaDestino')
    CREATE INDEX IX_silver_Trx_CuentaDestino ON silver.Transaccion (IdCuentaDestino, FechaTransaccion)
        WHERE IdCuentaDestino IS NOT NULL;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_silver_Trx_FechaAct')
    CREATE INDEX IX_silver_Trx_FechaAct ON silver.Transaccion (FechaActualizacion);
GO

/* ======================= Saldos (Parte 5) =======================
   silver.SaldoMovimiento: movimientos APROBADOS (Estado = 'A') ya
   desdoblados por cuenta (una transferencia = 2 filas: E y R).
   silver.SaldoCuentaMensual: consolidado por cuenta y mes con arrastre
   y conversion al TC de cierre. Es la fuente de gold.FactSaldosConsolidados. */
IF OBJECT_ID('silver.SaldoMovimiento') IS NULL
CREATE TABLE silver.SaldoMovimiento (
    IdTransaccion   bigint        NOT NULL,
    TipoMovimiento  char(1)       NOT NULL,      -- N normal / E envia / R recibe
    IdCuenta        bigint        NOT NULL,
    Periodo         int           NOT NULL,      -- yyyymm
    FechaTransaccion date         NOT NULL,
    Naturaleza      char(1)       NOT NULL,      -- D / C
    Monto           decimal(18,2) NOT NULL,      -- en moneda de la cuenta
    IdEjecucion     int           NULL,
    CONSTRAINT PK_silver_SaldoMovimiento PRIMARY KEY (IdTransaccion, TipoMovimiento),
    CONSTRAINT CK_silver_SaldoMov_TipoMov CHECK (TipoMovimiento IN ('N','E','R')),
    CONSTRAINT CK_silver_SaldoMov_Nat     CHECK (Naturaleza IN ('D','C'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_silver_SaldoMov_Cuenta')
    CREATE INDEX IX_silver_SaldoMov_Cuenta ON silver.SaldoMovimiento (IdCuenta, Periodo)
        INCLUDE (Naturaleza, Monto);
GO

IF OBJECT_ID('silver.SaldoCuentaMensual') IS NULL
CREATE TABLE silver.SaldoCuentaMensual (
    IdCuenta           bigint        NOT NULL,
    Periodo            int           NOT NULL,   -- yyyymm
    Anio               smallint      NOT NULL,
    Mes                tinyint       NOT NULL,
    FechaCierre        date          NOT NULL,   -- ultimo dia del mes
    IdMoneda           int           NOT NULL,
    IdSaldoInicial     bigint        NULL,
    SaldoInicial       decimal(18,2) NOT NULL,
    TotalCreditos      decimal(18,2) NOT NULL CONSTRAINT DF_silver_SCM_Cred DEFAULT (0),
    TotalDebitos       decimal(18,2) NOT NULL CONSTRAINT DF_silver_SCM_Deb  DEFAULT (0),
    SaldoFinal         decimal(18,2) NOT NULL,
    TipoCambioCierre   decimal(18,4) NULL,
    SaldoFinalCRC      decimal(18,2) NULL,
    IdEjecucion        int           NULL,
    FechaActualizacion datetime2(3)  NOT NULL CONSTRAINT DF_silver_SCM_Fecha DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_silver_SaldoCuentaMensual PRIMARY KEY (IdCuenta, Periodo),
    CONSTRAINT CK_silver_SCM_Mes   CHECK (Mes BETWEEN 1 AND 12),
    CONSTRAINT CK_silver_SCM_Final CHECK (SaldoFinal = SaldoInicial + TotalCreditos - TotalDebitos)
);
GO
