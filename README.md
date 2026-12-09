# ms-vehiculos · Pipeline CI/CD con Docker y AWS

**Asignatura:** DOY0101 Ingeniería DevOps · **Sección:** 801D
**Integrantes:** Diego Hernández · Jorge Abarca

Microservicio **ms-vehiculos** (Spring Boot 4 + Java 25 + MySQL) con un pipeline de
integración y entrega continua en **GitHub Actions** que prueba, analiza, construye,
publica y despliega automáticamente la aplicación en **AWS EC2** con **Docker Compose**.

---

## 1. Arquitectura del flujo

```
 git push a main
       │
       ▼
┌────────────────────── GitHub Actions ──────────────────────┐
│ 1. Build y pruebas (JUnit 5 + Mockito + JaCoCo)            │
│        │                                                   │
│        ├──► 2. SonarCloud (Quality Gate)                   │
│        └──► 3. Snyk (dependencias vulnerables)             │
│                    │  (si 1, 2 y 3 pasan)                  │
│                    ▼                                       │
│ 4. Imagen Docker: Hadolint → build → Trivy → Docker Hub    │
│                    │                                       │
│                    ▼                                       │
│ 5. Despliegue en AWS EC2 con Docker Compose (por SSH)      │
└────────────────────────────────────────────────────────────┘
                     │
                     ▼
     EC2 (Ubuntu) ── mysql_vehiculos + ms_vehiculos  →  http://IP/
```

Si **cualquier etapa falla, las siguientes no se ejecutan** (`needs:` en el workflow):
nada llega a producción sin pasar las pruebas y los controles de calidad y seguridad.

## 2. Estructura del repositorio

| Archivo / carpeta | Para qué sirve |
|---|---|
| `src/` | Código del microservicio y pruebas unitarias |
| `Dockerfile` | Imagen multi-stage: compila y prueba con Maven, ejecuta con JRE liviano |
| `.dockerignore` | Deja fuera de la imagen lo que no se necesita |
| `docker-compose.yml` | Orquestación: MySQL + ms-vehiculos con healthchecks y límites |
| `deploy/deploy.sh` | Script que el pipeline ejecuta en la EC2 para desplegar |
| `.github/workflows/ci-cd.yml` | Pipeline CI/CD completo |
| `.github/dependabot.yml` | Actualización automática de dependencias |
| `.env.example` | Variables necesarias (la clave real nunca se sube) |

## 3. Contenedores (IE1)

`Dockerfile` en dos etapas:

| Etapa | Imagen base | Qué hace |
|---|---|---|
| `build` | `maven:3.9-eclipse-temurin-25` | Descarga dependencias (capa en caché), compila y **corre las pruebas dentro del contenedor** (`mvn verify`): si una prueba falla, la imagen no se construye |
| final | `eclipse-temurin:25-jre-alpine` | Solo el JRE y el `.jar`: imagen más liviana y con menos superficie de ataque |

Buenas prácticas aplicadas: usuario **no root** (`USER 10001`), `HEALTHCHECK` contra
`/actuator/health`, límite de memoria de la JVM (`MaxRAMPercentage=75`) y revisión del
Dockerfile con **Hadolint** en el pipeline.

La imagen se publica en **Docker Hub** (`<usuario>/ms-vehiculos`) con dos etiquetas:
`latest` y el **SHA corto del commit** (ej. `b5de0fe`).

## 4. Pruebas automatizadas (IE2)

- **10 pruebas unitarias** (JUnit 5 + Mockito) sobre `VehiculoService`. Cubren los casos
  críticos del CRUD: listar, buscar, crear, actualizar y eliminar, y los errores
  (vehículo inexistente → 404, patente duplicada → 409).
- **JaCoCo** mide la cobertura (≈ 82 % de líneas); el reporte queda como artefacto
  `reporte-jacoco` en cada ejecución y SonarCloud lo importa.
- Las pruebas corren **dos veces**: en la etapa 1 del pipeline y dentro del contenedor al
  construir la imagen.

## 5. Calidad y seguridad (IE3)

| Herramienta | Qué revisa | Qué pasa si falla |
|---|---|---|
| **SonarCloud** | Bugs, vulnerabilidades, code smells, cobertura | `sonar.qualitygate.wait=true`: si el Quality Gate falla, el pipeline **se detiene** |
| **Snyk** | Dependencias Maven con vulnerabilidades conocidas | `--severity-threshold=high`: con vulnerabilidades altas o críticas **se detiene**. Reporte JSON como artefacto `reporte-snyk` |
| **Trivy** | Vulnerabilidades de la imagen Docker | `--exit-code 1 --severity CRITICAL`: la imagen **no se publica** |
| **Hadolint** | Buenas prácticas del Dockerfile | Falla la etapa 4 |
| **Dependabot** | Revisa semanalmente Maven, Docker y GitHub Actions | Abre Pull Requests con las actualizaciones |
| **GitHub Secrets** | Tokens, llave SSH y clave de BD | Nunca están escritos en el código |

**Ejemplo real de bloqueo:** en la primera ejecución Snyk encontró 6 vulnerabilidades
(2 críticas) en Jackson y Spring, y SonarCloud marcó 2 problemas de seguridad en el
workflow. El pipeline se detuvo; se actualizó Spring Boot a 4.0.10 y springdoc a 3.2.1,
y se cambió la instalación de Snyk por su binario oficial con HTTPS forzado.

![Pipeline bloqueado: Quality Gate fallido y checks en rojo](docs/img/pipeline-bloqueado-snyk.png)
![Problemas de seguridad detectados por SonarCloud](docs/img/sonarcloud-issues-seguridad.png)

**Escalabilidad y desempeño:** límites de CPU (0.75) y memoria (512 MB) por contenedor en
Compose, JVM ajustada al límite de memoria, healthchecks y `restart: unless-stopped`.

## 6. Despliegue automático en la nube (IE4)

En cada push a `main`, la etapa 5:

1. Se conecta por **SSH** a la EC2 (llave guardada en `EC2_SSH_KEY`).
2. Copia `docker-compose.yml` y `deploy/deploy.sh`.
3. `deploy.sh` descarga la imagen **del commit exacto**, levanta los servicios con
   `docker compose up -d` y espera a que el contenedor quede **healthy**.
4. Verifica `/actuator/health` y deja el resultado en el resumen de la ejecución.

### Secrets necesarios

| Secret | Uso |
|---|---|
| `SONAR_TOKEN` | Análisis en SonarCloud |
| `SNYK_TOKEN` | Análisis con Snyk |
| `DOCKERHUB_USERNAME` / `DOCKERHUB_TOKEN` | Publicar la imagen |
| `EC2_HOST` | IP pública de la EC2 (cambia al reiniciar el Learner Lab) |
| `EC2_SSH_KEY` | Llave privada SSH para conectarse a la EC2 |
| `DB_PASSWORD` | Clave de MySQL |

## 7. Orquestación con Docker Compose (IE5)

- `mysql` y `ms-vehiculos` en la misma red; el microservicio llega a la BD por el nombre `mysql`.
- `depends_on: condition: service_healthy`: la app no parte hasta que MySQL esté lista.
- Volumen `mysql_data`: los datos sobreviven a reinicios.
- MySQL solo escucha en `127.0.0.1` (no expuesta a internet); la app se publica en el puerto 80.

Ejecutar en local:

```bash
cp .env.example .env          # y poner una clave
docker compose up -d --build
curl http://localhost/actuator/health
```

## 8. Trazabilidad: del commit a producción

| Paso | Dónde se ve |
|---|---|
| Commit (mensaje con convención `feat:`, `fix:`, `ci:`…) | Historial de GitHub |
| Ejecución del pipeline para ese commit | Pestaña **Actions** (SHA y resumen) |
| Análisis de calidad de ese commit | SonarCloud (SHA del análisis) |
| Imagen construida con ese commit | Docker Hub, etiqueta = SHA corto |
| Versión que corre en la EC2 | `docker compose ps` muestra `ms-vehiculos:<SHA>` |

Así, ante un error en producción, se sabe exactamente qué commit está desplegado y qué
pruebas y análisis pasó.

## 9. Evidencias

| | |
|---|---|
| Pipeline completo | ![](docs/img/pipeline-5-etapas.png) |
| Pruebas, cobertura e imagen publicada | ![](docs/img/pipeline-resumen.png) |
| SonarCloud | ![](docs/img/sonarcloud-passed.png) |
| Snyk | ![](docs/img/snyk-ok.png) |
| Trivy | ![](docs/img/trivy-ok.png) |
| Docker Hub | ![](docs/img/dockerhub-imagen.png) |
| Dependabot | ![](docs/img/dependabot-prs.png) |
| Despliegue | ![](docs/img/deploy-log.png) |
| Contenedores en la EC2 | ![](docs/img/docker-compose-ps.png) |
| API funcionando | ![](docs/img/api-health.png) |
| Swagger | ![](docs/img/swagger.png) |

## 10. Uso de Inteligencia Artificial

Se utilizó **Claude (Anthropic)** como apoyo para: explicar paso a paso la configuración
de GitHub Actions, SonarCloud, Snyk, Docker Hub y AWS; proponer borradores de los
archivos de configuración (Dockerfile, workflow, Compose, script de despliegue), que el
equipo revisó, probó y ajustó; interpretar los logs de error del pipeline; y apoyar la
redacción de las secciones técnicas de este README.
Las conclusiones, justificaciones técnicas y reflexiones fueron escritas por el equipo,
sin IA, según las indicaciones de la evaluación. Referencia: https://bibliotecas.duoc.cl/ia

## 11. Conclusiones y reflexiones

> ✍️ **Esta sección la escribe el equipo, sin IA.**

### Justificación técnica (del equipo)
_(Escribir: por qué eligieron Docker Compose en EC2, SonarCloud, Snyk y Trivy, y cómo
eso asegura la calidad y la trazabilidad.)_

### Conclusión del equipo
_(Escribir)_

### Reflexión de Diego Hernández
_(Escribir: qué aprendiste y cuál fue tu aporte)_

### Reflexión de Jorge Abarca
_(Escribir: qué aprendió y cuál fue su aporte)_
