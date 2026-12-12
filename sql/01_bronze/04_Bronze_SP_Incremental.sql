/* =====================================================================
   Proyecto 02 - BFN Arquitectura Medallion
   Parte 2 (Douglas Ordonez) - 04_Bronze_SP_Incremental.sql
   Ingesta incremental con watermarks (ctl.Watermark) hacia bronze:
     - bronze.usp_Cargar_SaldoInicial  (watermark: IdSaldoInicial)
     - bronze.usp_Cargar_Transaccion   (watermark: IdRegistroOrigen)
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* =====================================================================
   1. Ingesta incremental de SaldoInicialCuenta
   ===================================================================== */
CREATE OR ALTER PROCEDURE bronze.usp_Cargar_SaldoInicial
    @IdEjecucionMaestra int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @IdEjecucion int;
    DECLARE @Desde       bigint = 0;
    DECLARE @Hasta       bigint = 0;
    DECLARE @Filas       int    = 0;
    DECLARE @Mensaje     nvarchar(2000);

    EXEC ctl.usp_Auditoria_Inicio
        @Capa               = 'bronze',
        @Proceso            = 'bronze.usp_Cargar_SaldoInicial',
        @Entidad            = 'bronze.SaldoInicialCuenta',
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @IdEjecucion        = @IdEjecucion OUTPUT;

    BEGIN TRY
        -- 1. Obtener el ultimo IdSaldoInicial procesado
        EXEC ctl.usp_Watermark_Obtener
            @Capa     = 'bronze',
            @Entidad  = 'SaldoInicialCuenta',
            @UltimoId = @Desde OUTPUT;

        -- 2. Obtener el maximo IdSaldoInicial disponible en el origen
        SELECT @Hasta = ISNULL(MAX(IdSaldoInicial), @Desde)
        FROM BFN_Operacional.dbo.SaldoInicialCuenta;

        -- 3. Insertar solo los registros nuevos y actualizar el watermark
        IF @Hasta > @Desde
        BEGIN
            BEGIN TRAN;

            INSERT INTO bronze.SaldoInicialCuenta
                (IdSaldoInicial, IdCuenta, FechaSaldoInicial, SaldoInicial, IdMoneda, IdEjecucion)
            SELECT
                IdSaldoInicial, IdCuenta, FechaSaldoInicial, SaldoInicial, IdMoneda, @IdEjecucion
            FROM BFN_Operacional.dbo.SaldoInicialCuenta
            WHERE IdSaldoInicial > @Desde
              AND IdSaldoInicial <= @Hasta;

            SET @Filas = @@ROWCOUNT;

            EXEC ctl.usp_Watermark_Actualizar
                @Capa        = 'bronze',
                @Entidad     = 'SaldoInicialCuenta',
                @UltimoId    = @Hasta,
                @UltimaFecha = NULL,
                @IdEjecucion = @IdEjecucion;

            COMMIT TRAN;
        END;

        -- 4. Cerrar auditoria
        SET @Mensaje = CASE
                           WHEN @Filas > 0 THEN N'Carga incremental de SaldoInicialCuenta completada.'
                           ELSE N'Sin registros nuevos en SaldoInicialCuenta (idempotente).'
                       END;

        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion = @IdEjecucion,
            @Extraidos   = @Filas,
            @Insertados  = @Filas,
            @Estado      = 'Exitoso',
            @Mensaje     = @Mensaje;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRAN;

        EXEC ctl.usp_Auditoria_Error @IdEjecucion = @IdEjecucion;
        THROW;
    END CATCH
END;
GO

/* =====================================================================
   2. Ingesta incremental de Transaccion
   ===================================================================== */
CREATE OR ALTER PROCEDURE bronze.usp_Cargar_Transaccion
    @IdEjecucionMaestra int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @IdEjecucion int;
    DECLARE @Desde       bigint = 0;
    DECLARE @Hasta       bigint = 0;
    DECLARE @Filas       int    = 0;
    DECLARE @Mensaje     nvarchar(2000);

    EXEC ctl.usp_Auditoria_Inicio
        @Capa               = 'bronze',
        @Proceso            = 'bronze.usp_Cargar_Transaccion',
        @Entidad            = 'bronze.Transaccion',
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @IdEjecucion        = @IdEjecucion OUTPUT;

    BEGIN TRY
        -- 1. Obtener el ultimo IdRegistroOrigen procesado
        EXEC ctl.usp_Watermark_Obtener
            @Capa     = 'bronze',
            @Entidad  = 'Transaccion',
            @UltimoId = @Desde OUTPUT;

        -- 2. Obtener el maximo IdRegistroOrigen disponible en el origen
        SELECT @Hasta = ISNULL(MAX(IdRegistroOrigen), @Desde)
        FROM BFN_Operacional.dbo.Transaccion;

        -- 3. Insertar solo los registros nuevos y actualizar el watermark
        IF @Hasta > @Desde
        BEGIN
            BEGIN TRAN;

            INSERT INTO bronze.Transaccion
                (IdRegistroOrigen, IdTransaccion, IdCuentaOrigen, IdCuentaDestino,
                 CodigoSucursal, IdTipoTransaccion, IdMoneda, FechaTransaccion,
                 FechaRegistro, Monto, Descripcion, NumeroReferencia, Estado, IdEjecucion)
            SELECT
                IdRegistroOrigen, IdTransaccion, IdCuentaOrigen, IdCuentaDestino,
                CodigoSucursal, IdTipoTransaccion, IdMoneda, FechaTransaccion,
                FechaRegistro, Monto, Descripcion, NumeroReferencia, Estado, @IdEjecucion
            FROM BFN_Operacional.dbo.Transaccion
            WHERE IdRegistroOrigen > @Desde
              AND IdRegistroOrigen <= @Hasta;

            SET @Filas = @@ROWCOUNT;

            EXEC ctl.usp_Watermark_Actualizar
                @Capa        = 'bronze',
                @Entidad     = 'Transaccion',
                @UltimoId    = @Hasta,
                @UltimaFecha = NULL,
                @IdEjecucion = @IdEjecucion;

            COMMIT TRAN;
        END;

        -- 4. Cerrar auditoria
        SET @Mensaje = CASE
                           WHEN @Filas > 0 THEN N'Carga incremental de Transaccion completada.'
                           ELSE N'Sin registros nuevos en Transaccion (idempotente).'
                       END;

        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion = @IdEjecucion,
            @Extraidos   = @Filas,
            @Insertados  = @Filas,
            @Estado      = 'Exitoso',
            @Mensaje     = @Mensaje;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRAN;

        EXEC ctl.usp_Auditoria_Error @IdEjecucion = @IdEjecucion;
        THROW;
    END CATCH
END;
GO