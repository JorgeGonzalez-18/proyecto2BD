/* =====================================================================
   Parte 5 - Silver: consolidado mensual de saldos
   silver.usp_Cargar_SaldoCuentaMensual

   Una fila por cuenta y mes (Periodo = yyyymm) desde el mes del saldo
   inicial de la cuenta hasta el ultimo periodo con movimientos.
     - SaldoInicial del 1er periodo = saldo inicial de la cuenta
       (silver.SaldoInicialCuenta; si hay varios, el mas antiguo).
     - SaldoInicial de los siguientes = SaldoFinal del mes anterior
       (suma acumulada por cuenta). Los meses sin movimientos tambien se
       generan para no romper el arrastre.
     - SaldoFinal = SaldoInicial + TotalCreditos - TotalDebitos, en la
       moneda de la cuenta (solo movimientos aprobados: silver.SaldoMovimiento).
     - TipoCambioCierre = ultimo TC del mes para la moneda (1 para CRC).
       Sin TC de cierre la fila queda con TC y SaldoFinalCRC nulos y se
       registra SAL_SIN_TC_CIERRE. Nunca se asume 1 para USD / EUR.
     - SaldoFinalCRC = ROUND(SaldoFinal * TipoCambioCierre, 2).

   Recalculo completo + MERGE que solo toca lo que cambio: una transaccion
   atrasada corrige su mes y el arrastre de todos los siguientes. Solo las
   filas modificadas cambian FechaActualizacion, que es la marca que usa
   gold.usp_Cargar_FactSaldosConsolidados para cargar de forma incremental.
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE silver.usp_Cargar_SaldoCuentaMensual
    @IdEjecucionMaestra int = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;

    DECLARE @Proceso varchar(128) = 'silver.usp_Cargar_SaldoCuentaMensual',
            @IdEjecucion int, @Ahora datetime2(3) = SYSDATETIME(),
            @PeriodoFin int, @MesFin date,
            @Extraidos int = 0, @Insertados int = 0, @Actualizados int = 0, @Eliminados int = 0,
            @SinTC int = 0, @Mensaje nvarchar(2000);
    DECLARE @Acciones TABLE (Accion nvarchar(10) NOT NULL);

    EXEC ctl.usp_Auditoria_Inicio 'silver', @Proceso, 'silver.SaldoCuentaMensual',
         @IdEjecucionMaestra, @IdEjecucion OUTPUT;
    BEGIN TRY
        /* 1. Saldo inicial de referencia (el mas antiguo de cada cuenta existente) */
        CREATE TABLE #SaldoIni (
            IdCuenta       bigint        NOT NULL PRIMARY KEY,
            IdMoneda       int           NOT NULL,
            IdSaldoInicial bigint        NOT NULL,
            MesInicio      date          NOT NULL,
            SaldoApertura  decimal(18,2) NOT NULL
        );
        INSERT INTO #SaldoIni (IdCuenta, IdMoneda, IdSaldoInicial, MesInicio, SaldoApertura)
        SELECT x.IdCuenta, c.IdMoneda, x.IdSaldoInicial,
               DATEFROMPARTS(YEAR(x.FechaSaldoInicial), MONTH(x.FechaSaldoInicial), 1), x.SaldoInicial
          FROM (SELECT s.*, ROW_NUMBER() OVER (PARTITION BY s.IdCuenta
                                               ORDER BY s.FechaSaldoInicial, s.IdSaldoInicial) AS Orden
                  FROM silver.SaldoInicialCuenta s) x
          JOIN silver.Cuenta c ON c.IdCuenta = x.IdCuenta
         WHERE x.Orden = 1;

        /* 2. Ultimo periodo a consolidar: el ultimo con movimientos (o el del saldo inicial) */
        SELECT @PeriodoFin = MAX(Periodo) FROM silver.SaldoMovimiento;
        SELECT @MesFin = MAX(m) FROM (
                   SELECT DATEFROMPARTS(@PeriodoFin / 100, @PeriodoFin % 100, 1) WHERE @PeriodoFin IS NOT NULL
                   UNION ALL SELECT MAX(MesInicio) FROM #SaldoIni) v (m);

        /* 3. Totales del mes por cuenta */
        CREATE TABLE #Totales (
            IdCuenta      bigint        NOT NULL,
            Periodo       int           NOT NULL,
            TotalCreditos decimal(18,2) NOT NULL,
            TotalDebitos  decimal(18,2) NOT NULL,
            PRIMARY KEY (IdCuenta, Periodo)
        );
        INSERT INTO #Totales (IdCuenta, Periodo, TotalCreditos, TotalDebitos)
        SELECT IdCuenta, Periodo,
               SUM(CASE WHEN Naturaleza = 'C' THEN Monto ELSE 0 END),
               SUM(CASE WHEN Naturaleza = 'D' THEN Monto ELSE 0 END)
          FROM silver.SaldoMovimiento
         GROUP BY IdCuenta, Periodo;

        /* 4. Una fila por cuenta y mes con arrastre */
        CREATE TABLE #Saldo (
            IdCuenta         bigint        NOT NULL,
            Periodo          int           NOT NULL,
            Anio             smallint      NOT NULL,
            Mes              tinyint       NOT NULL,
            FechaCierre      date          NOT NULL,
            IdMoneda         int           NOT NULL,
            IdSaldoInicial   bigint        NULL,
            SaldoInicial     decimal(18,2) NOT NULL,
            TotalCreditos    decimal(18,2) NOT NULL,
            TotalDebitos     decimal(18,2) NOT NULL,
            SaldoFinal       decimal(18,2) NOT NULL,
            TipoCambioCierre decimal(18,4) NULL,
            SaldoFinalCRC    decimal(18,2) NULL,
            PRIMARY KEY (IdCuenta, Periodo)
        );

        WITH Numeros AS (
            SELECT TOP (1200) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS k
              FROM sys.all_objects a CROSS JOIN sys.all_objects b
        ),
        Meses AS (
            SELECT si.IdCuenta, si.IdMoneda, si.IdSaldoInicial, si.SaldoApertura,
                   DATEADD(MONTH, n.k, si.MesInicio) AS InicioMes
              FROM #SaldoIni si
              JOIN Numeros n ON DATEADD(MONTH, n.k, si.MesInicio) <= @MesFin
        ),
        Acumulado AS (
            SELECT m.*, YEAR(m.InicioMes) * 100 + MONTH(m.InicioMes) AS Periodo,
                   ISNULL(t.TotalCreditos, 0) AS TotalCreditos,
                   ISNULL(t.TotalDebitos, 0)  AS TotalDebitos,
                   m.SaldoApertura
                     + SUM(ISNULL(t.TotalCreditos, 0) - ISNULL(t.TotalDebitos, 0))
                       OVER (PARTITION BY m.IdCuenta ORDER BY m.InicioMes ROWS UNBOUNDED PRECEDING) AS SaldoFinal
              FROM Meses m
              LEFT JOIN #Totales t
                     ON t.IdCuenta = m.IdCuenta
                    AND t.Periodo = YEAR(m.InicioMes) * 100 + MONTH(m.InicioMes)
        )
        INSERT INTO #Saldo (IdCuenta, Periodo, Anio, Mes, FechaCierre, IdMoneda, IdSaldoInicial,
                            SaldoInicial, TotalCreditos, TotalDebitos, SaldoFinal, TipoCambioCierre, SaldoFinalCRC)
        SELECT a.IdCuenta, a.Periodo, YEAR(a.InicioMes), MONTH(a.InicioMes), EOMONTH(a.InicioMes),
               a.IdMoneda, a.IdSaldoInicial,
               a.SaldoFinal - a.TotalCreditos + a.TotalDebitos,
               a.TotalCreditos, a.TotalDebitos, a.SaldoFinal,
               tc.Tasa,
               ROUND(a.SaldoFinal * tc.Tasa, 2)
          FROM Acumulado a
          LEFT JOIN silver.Moneda mo ON mo.IdMoneda = a.IdMoneda
         OUTER APPLY (
                SELECT CAST(1 AS decimal(18,4)) AS Tasa
                 WHERE mo.EsBase = 1 OR mo.CodigoISO = 'CRC'
                UNION ALL
                SELECT x.TipoCambioCRC
                  FROM (SELECT TOP (1) t.TipoCambioCRC
                          FROM silver.TipoCambio t
                         WHERE t.CodigoMoneda = mo.CodigoISO
                           AND t.Fecha >= a.InicioMes AND t.Fecha <= EOMONTH(a.InicioMes)
                         ORDER BY t.Fecha DESC) x
                 WHERE ISNULL(mo.EsBase, 0) = 0 AND mo.CodigoISO <> 'CRC'
             ) tc;
        SET @Extraidos = @@ROWCOUNT;
        SELECT @SinTC = COUNT(*) FROM #Saldo WHERE TipoCambioCierre IS NULL;

        BEGIN TRAN;
            /* 5. Periodos sin tipo de cambio de cierre */
            INSERT INTO ctl.Errores (IdEjecucion, Capa, Proceso, TablaOrigen, LlaveRegistro, CodigoRegla, Motivo, DatoOriginal)
            SELECT @IdEjecucion, 'silver', @Proceso, 'silver.SaldoCuentaMensual',
                   CONCAT(s.IdCuenta, '-', s.Periodo), 'SAL_SIN_TC_CIERRE',
                   CONCAT(N'No hay tipo de cambio de cierre para la moneda ', s.IdMoneda, N' en el periodo ', s.Periodo),
                   (SELECT s.IdCuenta, s.Periodo, s.IdMoneda, s.SaldoFinal FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
              FROM #Saldo s
             WHERE s.TipoCambioCierre IS NULL
               AND NOT EXISTS (SELECT 1 FROM ctl.Errores e
                                WHERE e.Capa = 'silver' AND e.TablaOrigen = 'silver.SaldoCuentaMensual'
                                  AND e.LlaveRegistro = CONCAT(s.IdCuenta, '-', s.Periodo)
                                  AND e.CodigoRegla = 'SAL_SIN_TC_CIERRE');

            /* 6. MERGE: solo se actualiza lo que cambio */
            MERGE silver.SaldoCuentaMensual AS d
            USING #Saldo AS o
               ON d.IdCuenta = o.IdCuenta AND d.Periodo = o.Periodo
            WHEN MATCHED AND EXISTS (
                    SELECT o.Anio, o.Mes, o.FechaCierre, o.IdMoneda, o.IdSaldoInicial, o.SaldoInicial,
                           o.TotalCreditos, o.TotalDebitos, o.SaldoFinal, o.TipoCambioCierre, o.SaldoFinalCRC
                    EXCEPT
                    SELECT d.Anio, d.Mes, d.FechaCierre, d.IdMoneda, d.IdSaldoInicial, d.SaldoInicial,
                           d.TotalCreditos, d.TotalDebitos, d.SaldoFinal, d.TipoCambioCierre, d.SaldoFinalCRC) THEN
                UPDATE SET Anio = o.Anio, Mes = o.Mes, FechaCierre = o.FechaCierre, IdMoneda = o.IdMoneda,
                           IdSaldoInicial = o.IdSaldoInicial, SaldoInicial = o.SaldoInicial,
                           TotalCreditos = o.TotalCreditos, TotalDebitos = o.TotalDebitos,
                           SaldoFinal = o.SaldoFinal, TipoCambioCierre = o.TipoCambioCierre,
                           SaldoFinalCRC = o.SaldoFinalCRC,
                           IdEjecucion = @IdEjecucion, FechaActualizacion = @Ahora
            WHEN NOT MATCHED BY TARGET THEN
                INSERT (IdCuenta, Periodo, Anio, Mes, FechaCierre, IdMoneda, IdSaldoInicial, SaldoInicial,
                        TotalCreditos, TotalDebitos, SaldoFinal, TipoCambioCierre, SaldoFinalCRC,
                        IdEjecucion, FechaActualizacion)
                VALUES (o.IdCuenta, o.Periodo, o.Anio, o.Mes, o.FechaCierre, o.IdMoneda, o.IdSaldoInicial, o.SaldoInicial,
                        o.TotalCreditos, o.TotalDebitos, o.SaldoFinal, o.TipoCambioCierre, o.SaldoFinalCRC,
                        @IdEjecucion, @Ahora)
            WHEN NOT MATCHED BY SOURCE THEN
                DELETE
            OUTPUT $action INTO @Acciones (Accion);
        COMMIT;

        SELECT @Insertados   = SUM(CASE WHEN Accion = 'INSERT' THEN 1 ELSE 0 END),
               @Actualizados = SUM(CASE WHEN Accion = 'UPDATE' THEN 1 ELSE 0 END),
               @Eliminados   = SUM(CASE WHEN Accion = 'DELETE' THEN 1 ELSE 0 END)
          FROM @Acciones;

        SET @Mensaje = CONCAT(N'Cuentas con saldo inicial: ', (SELECT COUNT(*) FROM #SaldoIni),
                              N'. Periodo final: ', ISNULL(CONVERT(varchar(6), @MesFin, 112), '-'),
                              N'. Filas sin TC de cierre: ', @SinTC,
                              N'. Filas eliminadas: ', ISNULL(@Eliminados, 0), N'.');
        EXEC ctl.usp_Auditoria_Fin @IdEjecucion, @Extraidos, @Insertados, @Actualizados,
             @Rechazados = NULL, @Estado = 'Exitoso', @Mensaje = @Mensaje;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC ctl.usp_Auditoria_Error @IdEjecucion;
        THROW;
    END CATCH
END;
GO
