Carrera: Ingeniería del Software Curso: ISW-623Bases deDatosAvanzadas Proyecto01 I.DESCRIPCION DEL PROBLEMA El Banco Financiero Nacional (BFN) requiere implementar un proceso de integración de datos que permita consolidar la información de sus operaciones bancarias para facilitar su análisis y la generación de información estratégica para la toma de decisiones.

Actualmente, la información se encuentra distribuida en diferentes fuentes de datos. La información de clientes, sucursales, cuentas y transacciones se almacena en una base de datos SQL Server denominada BFN_Operacional, mientras que los tipos de cambio se proporcionan mediante un archivo CSVy las sucursales mediante unarchivoExcel.

Como equipo de desarrollo, deberán diseñar e implementar una solución ETL utilizando SQL Server Integration Services (SSIS) que permita extraer, transformar y cargar los datos hacia un Data Warehouse bancario.

Objetivo del proyecto Desarrollar un proceso ETL mediante SSIS que integre información proveniente de diferentes fuentes de datos, utilizando una arquitectura de tres capas:

•Base de datos operacional: BFN_Operacional, proporcionada como fuente de datos.

•Área de preparación (Stage): base de datos que deberán diseñar y construir para almacenar temporalmente los datos extraídos de las fuentes.

•DataWarehouse:basededatos quedeberándiseñareimplementarpara almacenar la información transformada bajo un modelo dimensional.

La solución deberá implementar dos procesos ETL independientes y secuenciales: •ETL 01–Operacional a Stage: extraer los datos de SQL Server ylosarchivosCSV/ Excel, y cargarlos en las tablas correspondientes del área de preparación.

•ETL 02–Stage a Data Warehouse: validar, limpiar, transformar y cargar los datos desde Stage hacia el Data Warehouse.

•No se permitirá realizar cargas directamente desde las fuentes operacionales hacia el Data Warehouse.

Requerimientos funcionales del ETL La solución deberá cumplir con los siguientes requerimientos:

•Diseñar e implementar la base de datos Stage, incluyendo las tablas necesarias para almacenar los datos extraídos y la información de control de cada carga.

•Diseñar e implementar un Data Warehouse utilizando un modelo dimensional, considerando dimensiones como Cliente, Cuenta,Saldo Cuenta,Sucursal, Tipo de Transacción,MonedayFecha,asícomounatabladehechosparalas transacciones bancariasy otraparaalmacenar los saldos consolidados por cuenta y periodo.

•Implementar el proceso ETL 01 para extraer la información de las tablas de BFN_Operacional y delarchivo CSV de tipos de cambio, y el Excel de Sucursales, cargándola en Stage.

Carrera: Ingeniería del Software Curso: ISW-623Bases deDatosAvanzadas Proyecto01 •Implementar el proceso ETL 02 para realizar las transformaciones necesarias y cargar las dimensiones y la tabla de hechos del Data Warehouse.

•Implementarvalidacionesquepermitanidentificarregistrosinconsistentes, duplicados o que incumplan las reglas de negocio.

•Implementar un mecanismo de control de errores que permita registrar los registros rechazados y la descripción del problema encontrado.

•Implementar un mecanismo de auditoría que registre las ejecuciones de los paquetes ETL, fechas, cantidades de registros extraídos, cargados y rechazados, así como el estado de cada ejecución.

•Implementar un mecanismo de carga incremental que evite procesar nuevamente registros ya cargados y permita incorporar nuevas transacciones.

Consideraciones de implementación •Las transacciones bancarias deberán obtenerse exclusivamente de SQL Server.

•El archivo CSV será utilizado como fuente externa para obtener los tipos de cambio y Sucursales.

•La moneda base del Data Warehouse será el colón costarricense (CRC). •Las transacciones registradas en USD y EUR deberán convertirse a CRC utilizando el tipo de cambio correspondiente.

•Las dimensiones deberán cargarse antes que la tabla de hechos. •SedeberánutilizarcomponentesdeSSISparaextracción,transformación, validación y carga de datos.

•Los procesos de carga hacia Stage y hacia el Data Warehouse deberán poder ejecutarse y probarse independientemente.

•Se deberá garantizar que la ejecución repetida de los paquetes no genere registros duplicados.

•Para la carga de saldos tener en cuenta lo siguiente: oSolo las transacciones aprobadas (Estado = 'A') deben afectar los saldos.

oLas transferencias deben generar dos movimientos enel hecho:uno para la cuenta que envía el dinero y otro para la cuenta que lo recibe.

oLos movimientos deben conservar su moneda original y su equivalente en CRC.

oEl saldo inicial del primer período se obtiene delossaldos iniciales de la cuenta.

oEl saldo inicial de los siguientes meses corresponde al saldo final del mes anterior.

oPara los saldos en CRC se debe utilizar el tipo de cambio de cierre del período.

Orígenes de Datos •01_BFN_Operacional.zip: backupde SQLServerde la base de datosoperacional.

•02_TipoCambio.csv. •03_Sucursales.xlsx II.ENTREGABLES Cada equipo deberá presentar:

Carrera: Ingeniería del Software Curso: ISW-623Bases deDatosAvanzadas Proyecto01 1.Script SQL de creación de la base de datos:Stage/Data Warehouse y sus tablas.

2.Diagrama de arquitectura de la solución ETL. 3.Diagrama del modelode base de datosdimensional del Data Warehouse.

4.Proyecto SSIS con los paquetes desarrollados para ambos procesos ETL. 5.Implementación del control de errores y auditoría.

6.Evidencia de ejecución de las cargas iniciales e incrementales. 7.Documento técnico que describa la arquitectura implementada, los procesos desarrollados, las transformaciones realizadas y las pruebas ejecutadas.

III.EVALUACIÓN De acuerdo con los entregables establecidos y la definición del problema de detalla la calificación:

#EntregablePuntos 1Script SQL de creación de la base de datos: Stage / Data Warehouse y sus tablas.

5.0 2Diagrama de arquitectura de la solución ETL.5.0 3Diagrama del modelo de base de datos dimensional del Data Warehouse.

5.0 4Proyecto SSIS con los paquetes desarrollados para ambos procesos ETL.

25.0 5Implementación del control de errores y auditoría.

5.0 6Evidencia de ejecución de las cargas iniciales e incrementales.

2.5 7Documento técnico que describa la arquitectura implementada, los procesos desarrollados, las transformaciones realizadas y las pruebas ejecutadas.

2.5 8Defensa50.0 100.0