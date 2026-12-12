/* =====================================================================
   Parte 5 - Orquestador maestro Bronze -> Silver -> Gold
   ctl.usp_Master_Medallion

   1. Abre la corrida en ctl.EjecucionMaestra (Inicial / Incremental).
   2. Verifica que existan todos los SPs activos de ctl.PasoOrquestacion.
      Si falta alguno, cierra la corrida con Error y no ejecuta nada,
      salvo que @OmitirFaltantes = 1 (util mientras se integran las partes).
   3. Con @ReiniciarWatermarks = 1 (solo para @TipoCarga = 'Inicial') pone
      todas las marcas en 0 para reprocesar desde el inicio.
   4. Ejecuta los pasos en orden, pasando @IdEjecucionMaestra. Cada SP
      registra su propia auditoria. Al primer error se detiene: los pasos
      siguientes dependen de los anteriores.
   5. Cierra la corrida (Exitoso / Error) y devuelve el resumen de auditoria.

   Ejemplos:
     EXEC ctl.usp_Master_Medallion @TipoCarga = 'Inicial';
     EXEC ctl.usp_Master_Medallion;                         -- incremental
     EXEC ctl.usp_Master_Medallion @OmitirFaltantes = 1;    -- integracion parcial
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE ctl.usp_Master_Medallion
    @TipoCarga           varchar(20) = 'Incremental',
    @ReiniciarWatermarks bit         = 0,
    @OmitirFaltantes     bit         = 0,
    @MostrarResumen      bit         = 1,
    @IdEjecucionMaestra  int         = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Orden int, @Procedimiento nvarchar(256), @Faltantes nvarchar(2000),
            @Ejecutados int = 0, @Omitidos int = 0, @Mensaje nvarchar(2000);

    IF @TipoCarga NOT IN ('Inicial', 'Incremental')
        THROW 50010, N'@TipoCarga debe ser Inicial o Incremental.', 1;
    IF @ReiniciarWatermarks = 1 AND @TipoCarga <> 'Inicial'
        THROW 50011, N'@ReiniciarWatermarks solo se permite con @TipoCarga = ''Inicial''.', 1;

    EXEC ctl.usp_EjecucionMaestra_Inicio @TipoCarga, @IdEjecucionMaestra OUTPUT;

    /* Pasos activos que no existen en la base */
    SELECT @Faltantes = STUFF((
               SELECT N', ' + p.Procedimiento
                 FROM ctl.PasoOrquestacion p
                WHERE p.Activo = 1 AND OBJECT_ID(p.Procedimiento, 'P') IS NULL
                ORDER BY p.Orden
                  FOR XML PATH(''), TYPE).value('.', 'nvarchar(2000)'), 1, 2, N''),
           @Omitidos = (SELECT COUNT(*) FROM ctl.PasoOrquestacion p
                         WHERE p.Activo = 1 AND OBJECT_ID(p.Procedimiento, 'P') IS NULL);

    IF @Faltantes IS NOT NULL AND @OmitirFaltantes = 0
    BEGIN
        SET @Mensaje = LEFT(CONCAT(N'No se ejecuto ningun paso. Faltan SPs: ', @Faltantes), 2000);
        EXEC ctl.usp_EjecucionMaestra_Fin @IdEjecucionMaestra, 'Error', @Mensaje;
        THROW 50012, @Mensaje, 1;
    END;

    IF @ReiniciarWatermarks = 1
        EXEC ctl.usp_Watermark_Reiniciar;

    DECLARE Pasos CURSOR LOCAL FAST_FORWARD FOR
        SELECT p.Orden, p.Procedimiento
          FROM ctl.PasoOrquestacion p
         WHERE p.Activo = 1 AND OBJECT_ID(p.Procedimiento, 'P') IS NOT NULL
         ORDER BY p.Orden;
    OPEN Pasos;
    FETCH NEXT FROM Pasos INTO @Orden, @Procedimiento;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        BEGIN TRY
            EXEC @Procedimiento @IdEjecucionMaestra = @IdEjecucionMaestra;
            SET @Ejecutados += 1;
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0 ROLLBACK;
            SET @Mensaje = LEFT(CONCAT(N'Fallo el paso ', @Orden, N' (', @Procedimiento, N'): ',
                                       ERROR_MESSAGE(), N' Pasos exitosos: ', @Ejecutados, N'.'), 2000);
            CLOSE Pasos; DEALLOCATE Pasos;
            EXEC ctl.usp_EjecucionMaestra_Fin @IdEjecucionMaestra, 'Error', @Mensaje;
            THROW;
        END CATCH;
        FETCH NEXT FROM Pasos INTO @Orden, @Procedimiento;
    END;
    CLOSE Pasos; DEALLOCATE Pasos;

    SET @Mensaje = LEFT(CONCAT(N'Pasos ejecutados: ', @Ejecutados,
                               CASE WHEN @Omitidos > 0
                                    THEN CONCAT(N'. Omitidos por no existir (', @Omitidos, N'): ', @Faltantes)
                                    ELSE N'' END, N'.'), 2000);
    EXEC ctl.usp_EjecucionMaestra_Fin @IdEjecucionMaestra, 'Exitoso', @Mensaje;

    IF @MostrarResumen = 1
        SELECT IdEjecucion, Capa, Proceso, RegistrosExtraidos AS Extraidos, RegistrosInsertados AS Insertados,
               RegistrosActualizados AS Actualizados, RegistrosRechazados AS Rechazados,
               DuracionSegundos, Estado, Mensaje
          FROM ctl.vw_ResumenEjecuciones
         WHERE IdEjecucionMaestra = @IdEjecucionMaestra
         ORDER BY IdEjecucion;
END;
GO
