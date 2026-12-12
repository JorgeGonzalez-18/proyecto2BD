/* =====================================================================
   Ejecuta toda la Parte 1 en orden.
   Requiere modo SQLCMD (SSMS: Query > SQLCMD Mode) o sqlcmd por consola,
   ejecutado desde la carpeta raiz del repositorio:

     sqlcmd -S "(localdb)\MSSQLLocalDB" -E -i sql\00_setup\99_Ejecutar_Todo.sql
   ===================================================================== */
:on error exit
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

:r sql/00_setup/00_Crear_BD_Esquemas.sql
:r sql/04_control/01_Control_Tablas.sql
:r sql/04_control/02_Control_Procedimientos.sql
:r sql/01_bronze/01_Bronze_Tablas.sql
:r sql/02_silver/01_Silver_Tablas.sql
:r sql/03_gold/01_Gold_Dimensiones.sql
:r sql/03_gold/02_Gold_Hechos.sql
:r sql/00_setup/98_Verificar_Estructura.sql
