/* =====================================================================
   Parte 1 - Capa de control (ctl): procedimientos y vistas
   Contrato que usan los SPs de Bronze, Silver, Gold y el orquestador.
   Ver docs/arquitectura_medallion.md (seccion "Uso de ctl") para la
   plantilla de un SP de carga.
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------- Ejecucion maestra ---------- */
CREATE OR ALTER PROCEDURE ctl.usp_EjecucionMaestra_Inicio
    @TipoCarga          varchar(20) = 'Incremental',
    @IdEjecucionMaestra int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO ctl.EjecucionMaestra (TipoCarga) VALUES (@TipoCarga);
    SET @IdEjecucionMaestra = CAST(SCOPE_IDENTITY() AS int);
END;
GO

CREATE OR ALTER PROCEDURE ctl.usp_EjecucionMaestra_Fin
    @IdEjecucionMaestra int,
    @Estado             varchar(20),
    @Mensaje            nvarchar(2000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE ctl.EjecucionMaestra
       SET FechaFin = SYSDATETIME(),
           Estado   = @Estado,
           Mensaje  = @Mensaje
     WHERE IdEjecucionMaestra = @IdEjecucionMaestra;
END;
GO

/* ---------- Auditoria por proceso ---------- */
CREATE OR ALTER PROCEDURE ctl.usp_Auditoria_Inicio
    @Capa               varchar(10),
    @Proceso            varchar(128),
    @Entidad            varchar(100) = NULL,
    @IdEjecucionMaestra int          = NULL,
    @IdEjecucion        int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO ctl.Auditoria (IdEjecucionMaestra, Capa, Proceso, Entidad)
    VALUES (@IdEjecucionMaestra, @Capa, @Proceso, @Entidad);
    SET @IdEjecucion = CAST(SCOPE_IDENTITY() AS int);
END;
GO

/* @Rechazados NULL => se cuentan las filas de ctl.Errores de esta ejecucion */
CREATE OR ALTER PROCEDURE ctl.usp_Auditoria_Fin
    @IdEjecucion  int,
    @Extraidos    int = 0,
    @Insertados   int = 0,
    @Actualizados int = 0,
    @Rechazados   int = NULL,
    @Estado       varchar(20) = 'Exitoso',
    @Mensaje      nvarchar(2000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @Rechazados IS NULL
        SELECT @Rechazados = COUNT(*) FROM ctl.Errores WHERE IdEjecucion = @IdEjecucion;

    UPDATE ctl.Auditoria
       SET FechaFin              = SYSDATETIME(),
           RegistrosExtraidos    = ISNULL(@Extraidos, 0),
           RegistrosInsertados   = ISNULL(@Insertados, 0),
           RegistrosActualizados = ISNULL(@Actualizados, 0),
           RegistrosRechazados   = ISNULL(@Rechazados, 0),
           Estado                = @Estado,
           Mensaje               = @Mensaje
     WHERE IdEjecucion = @IdEjecucion;
END;
GO

/* Para llamar dentro de un BEGIN CATCH: marca la ejecucion en Error
   con el mensaje del error actual (no relanza; el SP llamador hace THROW). */
CREATE OR ALTER PROCEDURE ctl.usp_Auditoria_Error
    @IdEjecucion int
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @msg nvarchar(2000) =
        CONCAT(N'Error ', ERROR_NUMBER(), N' en ', ISNULL(ERROR_PROCEDURE(), N'-'),
               N' linea ', ERROR_LINE(), N': ', ERROR_MESSAGE());
    UPDATE ctl.Auditoria
       SET FechaFin = SYSDATETIME(),
           Estado   = 'Error',
           Mensaje  = @msg
     WHERE IdEjecucion = @IdEjecucion;
END;
GO

/* ---------- Errores / rechazos ----------
   Registro individual. Para rechazos masivos se recomienda un INSERT
   set-based directo a ctl.Errores con el mismo filtro NOT EXISTS.       */
CREATE OR ALTER PROCEDURE ctl.usp_Error_Registrar
    @IdEjecucion   int,
    @Capa          varchar(10),
    @Proceso       varchar(128),
    @TablaOrigen   varchar(100),
    @LlaveRegistro varchar(100),
    @CodigoRegla   varchar(50),
    @Motivo        nvarchar(500),
    @DatoOriginal  nvarchar(max) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM ctl.Errores
                   WHERE Capa = @Capa
                     AND TablaOrigen = @TablaOrigen
                     AND ISNULL(LlaveRegistro, '') = ISNULL(@LlaveRegistro, '')
                     AND CodigoRegla = @CodigoRegla)
        INSERT INTO ctl.Errores
            (IdEjecucion, Capa, Proceso, TablaOrigen, LlaveRegistro, CodigoRegla, Motivo, DatoOriginal)
        VALUES
            (@IdEjecucion, @Capa, @Proceso, @TablaOrigen, @LlaveRegistro, @CodigoRegla, @Motivo, @DatoOriginal);
END;
GO

/* ---------- Watermarks ---------- */
CREATE OR ALTER PROCEDURE ctl.usp_Watermark_Obtener
    @Capa        varchar(10),
    @Entidad     varchar(100),
    @UltimoId    bigint       OUTPUT,
    @UltimaFecha datetime2(3) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT @UltimoId = UltimoId, @UltimaFecha = UltimaFecha
      FROM ctl.Watermark
     WHERE Capa = @Capa AND Entidad = @Entidad;

    SET @UltimoId = ISNULL(@UltimoId, 0);
END;
GO

/* Solo avanza la marca (nunca la retrocede). Si la entidad no existe la crea. */
CREATE OR ALTER PROCEDURE ctl.usp_Watermark_Actualizar
    @Capa        varchar(10),
    @Entidad     varchar(100),
    @UltimoId    bigint       = NULL,
    @UltimaFecha datetime2(3) = NULL,
    @IdEjecucion int          = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE ctl.Watermark
       SET UltimoId    = CASE WHEN @UltimoId > UltimoId THEN @UltimoId ELSE UltimoId END,
           UltimaFecha = CASE WHEN @UltimaFecha > ISNULL(UltimaFecha, '0001-01-01')
                              THEN @UltimaFecha ELSE UltimaFecha END,
           IdEjecucion = ISNULL(@IdEjecucion, IdEjecucion),
           FechaActualizacion = SYSDATETIME()
     WHERE Capa = @Capa AND Entidad = @Entidad;

    IF @@ROWCOUNT = 0
        INSERT INTO ctl.Watermark (Capa, Entidad, UltimoId, UltimaFecha, IdEjecucion)
        VALUES (@Capa, @Entidad, ISNULL(@UltimoId, 0), @UltimaFecha, @IdEjecucion);
END;
GO

/* Reinicia marcas a 0 para probar una carga inicial.
   Sin parametros reinicia todas; con @Capa / @Entidad filtra. */
CREATE OR ALTER PROCEDURE ctl.usp_Watermark_Reiniciar
    @Capa    varchar(10)  = NULL,
    @Entidad varchar(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE ctl.Watermark
       SET UltimoId = 0, UltimaFecha = NULL, IdEjecucion = NULL,
           FechaActualizacion = SYSDATETIME()
     WHERE (@Capa IS NULL OR Capa = @Capa)
       AND (@Entidad IS NULL OR Entidad = @Entidad);
END;
GO

/* ---------- Vistas de consulta / evidencias ---------- */
CREATE OR ALTER VIEW ctl.vw_ResumenEjecuciones
AS
SELECT a.IdEjecucionMaestra,
       m.TipoCarga,
       a.IdEjecucion,
       a.Capa,
       a.Proceso,
       a.Entidad,
       a.FechaInicio,
       a.FechaFin,
       a.DuracionSegundos,
       a.RegistrosExtraidos,
       a.RegistrosInsertados,
       a.RegistrosActualizados,
       a.RegistrosRechazados,
       a.Estado,
       a.Mensaje
FROM ctl.Auditoria a
LEFT JOIN ctl.EjecucionMaestra m ON m.IdEjecucionMaestra = a.IdEjecucionMaestra;
GO

CREATE OR ALTER VIEW ctl.vw_ErroresPorRegla
AS
SELECT e.Capa,
       e.TablaOrigen,
       e.CodigoRegla,
       r.Descripcion,
       COUNT(*)          AS Cantidad,
       MAX(e.FechaError) AS UltimoError
FROM ctl.Errores e
LEFT JOIN ctl.ReglaValidacion r ON r.CodigoRegla = e.CodigoRegla
GROUP BY e.Capa, e.TablaOrigen, e.CodigoRegla, r.Descripcion;
GO

/* ---------- Parametros de configuracion ---------- */
CREATE OR ALTER PROCEDURE ctl.usp_Parametro_Establecer
    @Nombre varchar(50),
    @Valor  nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE ctl.Parametro
       SET Valor = @Valor, FechaActualizacion = SYSDATETIME()
     WHERE Nombre = @Nombre;

    IF @@ROWCOUNT = 0
        INSERT INTO ctl.Parametro (Nombre, Valor) VALUES (@Nombre, @Valor);
END;
GO
