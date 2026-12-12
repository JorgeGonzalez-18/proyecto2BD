/* Tablas de trabajo para el calculo de FactSaldosConsolidados */
USE BFN_DW;
GO

/* Movimientos aprobados y validos por cuenta y periodo (yyyymm) */
IF OBJECT_ID('dbo.Wrk_SaldoMovimiento') IS NULL
CREATE TABLE dbo.Wrk_SaldoMovimiento (
    CuentaKey      int           NOT NULL,
    Periodo        int           NOT NULL,
    IdTransaccion  bigint        NOT NULL,
    TipoMovimiento char(1)       NOT NULL,
    Creditos       decimal(18,2) NOT NULL,
    Debitos        decimal(18,2) NOT NULL
);
GO

/* Saldo por cuenta y mes, con arrastre del saldo final al mes siguiente */
IF OBJECT_ID('dbo.Wrk_SaldoArrastre') IS NULL
CREATE TABLE dbo.Wrk_SaldoArrastre (
    CuentaKey      int           NOT NULL,
    FechaKey       int           NOT NULL,   -- ultimo dia del periodo
    MonedaKey      int           NOT NULL,
    SaldoCuentaKey int           NOT NULL,
    Periodo        int           NOT NULL,   -- yyyymm
    SaldoInicial   decimal(18,2) NOT NULL,
    TotalCreditos  decimal(18,2) NOT NULL,
    TotalDebitos   decimal(18,2) NOT NULL,
    SaldoFinal     decimal(18,2) NOT NULL
);
GO
