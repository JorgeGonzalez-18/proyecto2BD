# Evidencias de ejecución

Pruebas del 30/11/2026 en una instancia LocalDB de SQL Server 2025, con el backup original de `BFN_Operacional` y los paquetes de P1 a P5 integrados. La auditoría incluye las 21 ejecuciones de paquetes de la secuencia.

| Archivo | Contenido |
|---|---|
| `01_Master_ETL01_carga_inicial.png` | `Master_ETL01_Stage` ejecutado correctamente en Visual Studio |
| `02_Secuencia_inicial_reejecucion_incremental.png` | Secuencia completa de pruebas finalizada con éxito |
| `03_Verificacion_final.txt` | Salida de `pruebas/02_Verificacion.sql`: conteos, reglas, auditoría y rechazos |
| `04_Resultados_por_fase.txt` | Filas y totales después de cada fase y saldos actualizados |
| `05_Master_ETL02_hechos.png` | `Master_ETL02_DW` ejecutado por separado al final, sin datos nuevos: 0 insertados y 0 actualizados |

## Secuencia ejecutada

Un paquete auxiliar, que no forma parte del proyecto entregado, ejecutó en orden:

1. **Inicial:** `Master_ETL01_Stage`, `Master_ETL02_DW`.
2. **Reejecución:** `Master_ETL01_Stage`, `Master_ETL02_DW`, sin cambios en el origen.
3. **Incremental:** `01_Insertar_Transacciones_Incremental.sql`, `Master_ETL01_Stage`, `Master_ETL02_DW`.

Para el entorno de pruebas se ajustaron el servidor y la ruta de archivos de las conexiones.
