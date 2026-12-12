/* Tablas y procedimientos de control: auditoria, incremental y errores */
USE BFN_Stage;
GO

/* ===== 1. Auditoria de ejecuciones ===== */
IF OBJECT_ID('dbo.Ctl_AuditoriaETL') IS NULL
CREATE TABLE dbo.Ctl_AuditoriaETL (
    IdEjecucion         int IDENTITY(1,1) PRIMARY KEY,
    NombrePaquete       varchar(100) NOT NULL,
    FechaInicio         datetime2    NOT NULL DEFAULT SYSDATETIME(),
    FechaFin            datetime2    NULL,
    RegistrosExtraidos  int          NOT NULL DEFAULT 0,
    RegistrosCargados   int          NOT NULL DEFAULT 0,
    RegistrosRechazados int          NOT NULL DEFAULT 0,
    Estado              varchar(20)  NOT NULL DEFAULT 'EnProceso',
    Mensaje             varchar(500) NULL,
    CONSTRAINT CK_Auditoria_Estado
        CHECK (Estado IN ('EnProceso','Exitoso','Error'))
);
GO

/* ===== 2. Control incremental ===== */
IF OBJECT_ID('dbo.Ctl_ControlIncremental') IS NULL
CREATE TABLE dbo.Ctl_ControlIncremental (
    Entidad              varchar(100) NOT NULL PRIMARY KEY,
    UltimoIdProcesado    bigint       NOT NULL DEFAULT 0,
    UltimaFechaProcesada datetime2    NULL,
    FechaActualizacion   datetime2    NOT NULL DEFAULT SYSDATETIME()
);
GO

-- Entidades iniciales (watermark en 0 = primera carga trae todo)
INSERT INTO dbo.Ctl_ControlIncremental (Entidad)
SELECT v.Entidad
FROM (VALUES ('Transaccion'), ('SaldoInicialCuenta'), ('Cliente'), ('Cuenta'),
             ('DW_Transaccion'), ('DW_SaldoInicialCuenta')) AS v(Entidad)
WHERE NOT EXISTS (SELECT 1 FROM dbo.Ctl_ControlIncremental c WHERE c.Entidad = v.Entidad);
GO

/* ===== 3. Registro de errores / rechazos ===== */
IF OBJECT_ID('dbo.Ctl_Errores') IS NULL
CREATE TABLE dbo.Ctl_Errores (
    IdError        int IDENTITY(1,1) PRIMARY KEY,
    IdEjecucion    int           NULL,
    NombrePaquete  varchar(100)  NULL,
    TablaOrigen    varchar(100)  NULL,
    LlaveRegistro  varchar(100)  NULL,
    Motivo         varchar(500)  NOT NULL,
    DatoOriginal   nvarchar(max) NULL,
    FechaError     datetime2     NOT NULL DEFAULT SYSDATETIME()
);
GO

/* ===== 4. Procedimientos ===== */
CREATE OR ALTER PROCEDURE dbo.usp_Auditoria_Inicio
    @NombrePaquete varchar(100),
    @IdEjecucion   int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.Ctl_AuditoriaETL (NombrePaquete, Estado)
    VALUES (@NombrePaquete, 'EnProceso');
    SET @IdEjecucion = SCOPE_IDENTITY();
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Auditoria_Fin
    @IdEjecucion int,
    @Extraidos   int,
    @Cargados    int,
    @Rechazados  int,
    @Estado      varchar(20),
    @Mensaje     varchar(500) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.Ctl_AuditoriaETL
       SET FechaFin = SYSDATETIME(),
           RegistrosExtraidos  = ISNULL(@Extraidos, 0),
           RegistrosCargados   = ISNULL(@Cargados, 0),
           RegistrosRechazados = ISNULL(@Rechazados, 0),
           Estado  = @Estado,
           Mensaje = @Mensaje
     WHERE IdEjecucion = @IdEjecucion;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Error_Registrar
    @IdEjecucion   int,
    @NombrePaquete varchar(100),
    @TablaOrigen   varchar(100),
    @LlaveRegistro varchar(100),
    @Motivo        varchar(500),
    @DatoOriginal  nvarchar(max) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.Ctl_Errores
        (IdEjecucion, NombrePaquete, TablaOrigen, LlaveRegistro, Motivo, DatoOriginal)
    VALUES
        (@IdEjecucion, @NombrePaquete, @TablaOrigen, @LlaveRegistro, @Motivo, @DatoOriginal);
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Incremental_Obtener
    @Entidad           varchar(100),
    @UltimoIdProcesado bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT @UltimoIdProcesado = UltimoIdProcesado
      FROM dbo.Ctl_ControlIncremental
     WHERE Entidad = @Entidad;
    SET @UltimoIdProcesado = ISNULL(@UltimoIdProcesado, 0);
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Incremental_Actualizar
    @Entidad           varchar(100),
    @UltimoIdProcesado bigint
AS
BEGIN
    SET NOCOUNT ON;
    MERGE dbo.Ctl_ControlIncremental AS t
    USING (SELECT @Entidad AS Entidad) AS s ON t.Entidad = s.Entidad
    WHEN MATCHED AND @UltimoIdProcesado > t.UltimoIdProcesado THEN
        UPDATE SET UltimoIdProcesado = @UltimoIdProcesado,
                   UltimaFechaProcesada = SYSDATETIME(),
                   FechaActualizacion = SYSDATETIME()
    WHEN NOT MATCHED THEN
        INSERT (Entidad, UltimoIdProcesado, UltimaFechaProcesada)
        VALUES (@Entidad, @UltimoIdProcesado, SYSDATETIME());
END;
GO