/* =====================================================================
   Parte 1 - Capa de control (ctl): tablas
   - ctl.EjecucionMaestra : una fila por corrida del orquestador
   - ctl.Auditoria        : una fila por proceso/SP ejecutado en cada capa
   - ctl.Watermark        : ultima llave/fecha procesada por capa y entidad
   - ctl.Errores          : registros rechazados y su motivo
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ===== 1. Ejecucion maestra (orquestador Bronze -> Silver -> Gold) ===== */
IF OBJECT_ID('ctl.EjecucionMaestra') IS NULL
CREATE TABLE ctl.EjecucionMaestra (
    IdEjecucionMaestra int IDENTITY(1,1) NOT NULL
        CONSTRAINT PK_EjecucionMaestra PRIMARY KEY,
    TipoCarga    varchar(20)  NOT NULL
        CONSTRAINT DF_EjecMaestra_TipoCarga DEFAULT ('Incremental'),
    FechaInicio  datetime2(3) NOT NULL
        CONSTRAINT DF_EjecMaestra_FechaInicio DEFAULT (SYSDATETIME()),
    FechaFin     datetime2(3) NULL,
    Estado       varchar(20)  NOT NULL
        CONSTRAINT DF_EjecMaestra_Estado DEFAULT ('EnProceso'),
    Mensaje      nvarchar(2000) NULL,
    Usuario      sysname      NOT NULL
        CONSTRAINT DF_EjecMaestra_Usuario DEFAULT (SUSER_SNAME()),
    CONSTRAINT CK_EjecMaestra_TipoCarga CHECK (TipoCarga IN ('Inicial','Incremental')),
    CONSTRAINT CK_EjecMaestra_Estado    CHECK (Estado IN ('EnProceso','Exitoso','Error'))
);
GO

/* ===== 2. Auditoria por proceso ===== */
IF OBJECT_ID('ctl.Auditoria') IS NULL
CREATE TABLE ctl.Auditoria (
    IdEjecucion          int IDENTITY(1,1) NOT NULL
        CONSTRAINT PK_Auditoria PRIMARY KEY,
    IdEjecucionMaestra   int          NULL
        CONSTRAINT FK_Auditoria_EjecMaestra
        REFERENCES ctl.EjecucionMaestra (IdEjecucionMaestra),
    Capa                 varchar(10)  NOT NULL,
    Proceso              varchar(128) NOT NULL,   -- nombre del SP, ej. silver.usp_Cargar_Transaccion
    Entidad              varchar(100) NULL,       -- tabla destino, ej. gold.FactTransacciones
    FechaInicio          datetime2(3) NOT NULL
        CONSTRAINT DF_Auditoria_FechaInicio DEFAULT (SYSDATETIME()),
    FechaFin             datetime2(3) NULL,
    RegistrosExtraidos   int NOT NULL CONSTRAINT DF_Auditoria_Extraidos   DEFAULT (0),
    RegistrosInsertados  int NOT NULL CONSTRAINT DF_Auditoria_Insertados  DEFAULT (0),
    RegistrosActualizados int NOT NULL CONSTRAINT DF_Auditoria_Actualizados DEFAULT (0),
    RegistrosRechazados  int NOT NULL CONSTRAINT DF_Auditoria_Rechazados  DEFAULT (0),
    Estado               varchar(20)  NOT NULL
        CONSTRAINT DF_Auditoria_Estado DEFAULT ('EnProceso'),
    Mensaje              nvarchar(2000) NULL,
    Usuario              sysname NOT NULL
        CONSTRAINT DF_Auditoria_Usuario DEFAULT (SUSER_SNAME()),
    DuracionSegundos AS (DATEDIFF(SECOND, FechaInicio, FechaFin)),
    CONSTRAINT CK_Auditoria_Capa   CHECK (Capa IN ('bronze','silver','gold','ctl')),
    CONSTRAINT CK_Auditoria_Estado CHECK (Estado IN ('EnProceso','Exitoso','Error'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_Auditoria_Maestra')
    CREATE INDEX IX_Auditoria_Maestra ON ctl.Auditoria (IdEjecucionMaestra);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_Auditoria_Capa_Proceso')
    CREATE INDEX IX_Auditoria_Capa_Proceso ON ctl.Auditoria (Capa, Proceso, FechaInicio);
GO

/* ===== 3. Watermarks (control incremental) =====
   Cada capa lleva su propia marca para poder ejecutarse y probarse sola:
     bronze : ultima llave extraida de BFN_Operacional
     silver : ultimo IdIngesta de bronze procesado
     gold   : ultima llave de silver cargada al hecho                        */
IF OBJECT_ID('ctl.Watermark') IS NULL
CREATE TABLE ctl.Watermark (
    Capa               varchar(10)  NOT NULL,
    Entidad            varchar(100) NOT NULL,
    UltimoId           bigint       NOT NULL CONSTRAINT DF_Watermark_UltimoId DEFAULT (0),
    UltimaFecha        datetime2(3) NULL,
    IdEjecucion        int          NULL,          -- ultima ejecucion que la movio
    FechaActualizacion datetime2(3) NOT NULL
        CONSTRAINT DF_Watermark_FechaAct DEFAULT (SYSDATETIME()),
    Descripcion        varchar(200) NULL,
    CONSTRAINT PK_Watermark PRIMARY KEY (Capa, Entidad),
    CONSTRAINT CK_Watermark_Capa CHECK (Capa IN ('bronze','silver','gold'))
);
GO

-- Entidades iniciales: UltimoId = 0 -> la primera corrida es carga completa.
INSERT INTO ctl.Watermark (Capa, Entidad, Descripcion)
SELECT v.Capa, v.Entidad, v.Descripcion
FROM (VALUES
    ('bronze', 'Transaccion',        'IdRegistroOrigen max extraido de BFN_Operacional.Transaccion'),
    ('bronze', 'SaldoInicialCuenta', 'IdSaldoInicial max extraido de BFN_Operacional'),
    ('silver', 'Transaccion',        'IdIngesta max de bronze.Transaccion procesado'),
    ('silver', 'SaldoInicialCuenta', 'IdIngesta max de bronze.SaldoInicialCuenta procesado'),
    ('gold',   'FactTransacciones',  'IdRegistroOrigen max de silver.Transaccion cargado al hecho'),
    ('gold',   'FactSaldosConsolidados', 'UltimaFecha = FechaActualizacion max de silver.Transaccion considerada')
) AS v (Capa, Entidad, Descripcion)
WHERE NOT EXISTS (SELECT 1 FROM ctl.Watermark w
                  WHERE w.Capa = v.Capa AND w.Entidad = v.Entidad);
GO

/* ===== 4. Errores / rechazos =====
   Lo usan todas las capas (principalmente Silver). La combinacion
   Capa + TablaOrigen + LlaveRegistro + CodigoRegla identifica un rechazo:
   ctl.usp_Error_Registrar no lo duplica si se re-ejecuta el proceso.     */
IF OBJECT_ID('ctl.Errores') IS NULL
CREATE TABLE ctl.Errores (
    IdError        bigint IDENTITY(1,1) NOT NULL
        CONSTRAINT PK_Errores PRIMARY KEY,
    IdEjecucion    int          NULL
        CONSTRAINT FK_Errores_Auditoria REFERENCES ctl.Auditoria (IdEjecucion),
    Capa           varchar(10)  NOT NULL,
    Proceso        varchar(128) NULL,
    TablaOrigen    varchar(100) NOT NULL,      -- ej. bronze.Transaccion
    LlaveRegistro  varchar(100) NULL,          -- ej. IdTransaccion / IdIngesta
    CodigoRegla    varchar(50)  NOT NULL,      -- ej. TRX_MONTO_INVALIDO
    Motivo         nvarchar(500) NOT NULL,
    DatoOriginal   nvarchar(max) NULL,         -- fila original (sugerido: FOR JSON)
    FechaError     datetime2(3) NOT NULL
        CONSTRAINT DF_Errores_Fecha DEFAULT (SYSDATETIME()),
    CONSTRAINT CK_Errores_Capa CHECK (Capa IN ('bronze','silver','gold'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_Errores_Llave')
    CREATE INDEX IX_Errores_Llave
        ON ctl.Errores (Capa, TablaOrigen, LlaveRegistro, CodigoRegla);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_Errores_Ejecucion')
    CREATE INDEX IX_Errores_Ejecucion ON ctl.Errores (IdEjecucion);
GO

/* ===== 5. Parametros de configuracion =====
   Rutas de los archivos fuente. Las usan los SPs de Bronze cuando el
   orquestador los llama sin parametros. Configurar una vez por maquina:
     EXEC ctl.usp_Parametro_Establecer 'RutaTipoCambio', N'C:\ruta\02_TipoCambio.csv';
     EXEC ctl.usp_Parametro_Establecer 'RutaSucursales', N'C:\ruta\03_Sucursales.xlsx';  */
IF OBJECT_ID('ctl.Parametro') IS NULL
CREATE TABLE ctl.Parametro (
    Nombre             varchar(50)    NOT NULL CONSTRAINT PK_Parametro PRIMARY KEY,
    Valor              nvarchar(500)  NULL,
    Descripcion        nvarchar(300)  NULL,
    FechaActualizacion datetime2(3)   NOT NULL
        CONSTRAINT DF_Parametro_Fecha DEFAULT (SYSDATETIME())
);
GO
INSERT INTO ctl.Parametro (Nombre, Valor, Descripcion)
SELECT v.Nombre, v.Valor, v.Descripcion
FROM (VALUES
    ('RutaTipoCambio',        NULL,  N'Ruta completa de 02_TipoCambio.csv (la lee el servicio de SQL Server)'),
    ('RutaSucursales',        NULL,  N'Ruta completa de 03_Sucursales.xlsx o de su version .csv'),
    ('DelimitadorSucursales', N';',  N'Separador si 03_Sucursales es .csv')
) AS v (Nombre, Valor, Descripcion)
WHERE NOT EXISTS (SELECT 1 FROM ctl.Parametro p WHERE p.Nombre = v.Nombre);
GO

/* ===== 6. Catalogo de reglas de validacion (referencia para el equipo) ===== */
IF OBJECT_ID('ctl.ReglaValidacion') IS NULL
CREATE TABLE ctl.ReglaValidacion (
    CodigoRegla  varchar(50)   NOT NULL CONSTRAINT PK_ReglaValidacion PRIMARY KEY,
    Capa         varchar(10)   NOT NULL,
    Entidad      varchar(100)  NOT NULL,
    Descripcion  nvarchar(300) NOT NULL,
    Severidad    varchar(10)   NOT NULL
        CONSTRAINT DF_ReglaValidacion_Severidad DEFAULT ('ERROR'),
    CONSTRAINT CK_ReglaValidacion_Severidad CHECK (Severidad IN ('ERROR','WARNING'))
);
GO
-- Bases creadas antes de agregar Severidad (la usa la Parte 3)
IF COL_LENGTH('ctl.ReglaValidacion', 'Severidad') IS NULL
BEGIN
    ALTER TABLE ctl.ReglaValidacion ADD Severidad varchar(10) NOT NULL
        CONSTRAINT DF_ReglaValidacion_Severidad DEFAULT ('ERROR');
    EXEC ('ALTER TABLE ctl.ReglaValidacion ADD
        CONSTRAINT CK_ReglaValidacion_Severidad CHECK (Severidad IN (''ERROR'',''WARNING''));');
END;
GO
INSERT INTO ctl.ReglaValidacion (CodigoRegla, Capa, Entidad, Descripcion)
SELECT v.CodigoRegla, v.Capa, v.Entidad, v.Descripcion
FROM (VALUES
    ('GEN_LLAVE_NULA',        'silver', '*',              N'Llave de negocio nula'),
    ('GEN_DUPLICADO',         'silver', '*',              N'Registro duplicado por llave de negocio'),
    ('GEN_OBLIGATORIO_NULO',  'silver', '*',              N'Campo obligatorio nulo o vacio'),
    ('CLI_CORREO_INVALIDO',   'silver', 'Cliente',        N'Correo con formato invalido'),
    ('CTA_CLIENTE_NO_EXISTE', 'silver', 'Cuenta',         N'Cliente de la cuenta no existe'),
    ('CTA_SUCURSAL_NO_EXISTE','silver', 'Cuenta',         N'Sucursal de la cuenta no existe'),
    ('CTA_MONEDA_NO_EXISTE',  'silver', 'Cuenta',         N'Moneda de la cuenta no existe'),
    ('SAL_CUENTA_NO_EXISTE',  'silver', 'SaldoInicialCuenta', N'Cuenta del saldo inicial no existe'),
    ('TC_VALOR_INVALIDO',     'silver', 'TipoCambio',     N'Tipo de cambio no numerico o <= 0'),
    ('TC_FECHA_INVALIDA',     'silver', 'TipoCambio',     N'Fecha de tipo de cambio no valida'),
    ('TRX_FECHA_INVALIDA',    'silver', 'Transaccion',    N'Fecha de transaccion no convertible'),
    ('TRX_FECHA_FUTURA',      'silver', 'Transaccion',    N'Fecha de transaccion posterior a la fecha de carga'),
    ('TRX_MONTO_INVALIDO',    'silver', 'Transaccion',    N'Monto nulo, cero o negativo'),
    ('TRX_CUENTA_NO_EXISTE',  'silver', 'Transaccion',    N'Cuenta origen o destino no existe'),
    ('TRX_TIPO_NO_EXISTE',    'silver', 'Transaccion',    N'Tipo de transaccion no existe'),
    ('TRX_MONEDA_NO_EXISTE',  'silver', 'Transaccion',    N'Moneda no existe'),
    ('TRX_TRANSF_INCOMPLETA', 'silver', 'Transaccion',    N'Transferencia sin cuenta destino o con la misma cuenta'),
    ('TRX_SIN_TIPO_CAMBIO',   'silver', 'Transaccion',    N'No hay tipo de cambio para la fecha y moneda'),
    ('SAL_SIN_TC_CIERRE',     'silver', 'SaldoCuentaMensual', N'No hay tipo de cambio de cierre para el periodo'),
    ('GLD_LLAVE_NO_RESUELTA', 'gold',   '*',              N'No se encontro la llave sustituta en la dimension')
) AS v (CodigoRegla, Capa, Entidad, Descripcion)
WHERE NOT EXISTS (SELECT 1 FROM ctl.ReglaValidacion r WHERE r.CodigoRegla = v.CodigoRegla);
GO
