# ms-vehiculos · DevOps de punta a punta: CI/CD, Kubernetes y observabilidad en AWS

**Asignatura:** DOY0101 Ingeniería DevOps · **Sección:** 801D
**Integrantes:** Diego Hernández · Jorge Abarca

Microservicio **ms-vehiculos** (Spring Boot 4 + Java 25 + MySQL) con un pipeline de
**GitHub Actions** que audita políticas, prueba, analiza, construye, publica y despliega
automáticamente en **Kubernetes (k3s) sobre AWS EC2**, con monitoreo, alarmas y dashboard
en **Amazon CloudWatch**.

Este es el **repositorio final del proyecto**. Reúne el trabajo de las tres evaluaciones:

| Evaluación | Contenido | Dónde está |
|---|---|---|
| EP1 | Microservicio Spring Boot (API REST + MySQL) | [jabarcal20/ep1-biblioteca-springboot](https://github.com/jabarcal20/ep1-biblioteca-springboot/) |
| EP2 | Docker, pipeline CI/CD (calidad y seguridad), despliegue en EC2 con Docker Compose | [Diegogameryt-droid/devopsev2](https://github.com/Diegogameryt-droid/devopsev2) y en este repo |
| EP3 | Kubernetes, monitoreo y alarmas en CloudWatch, dashboard W1-W8, políticas de cumplimiento | **Este repositorio** |
| EFT | Staging con pruebas de aceptación, aprobación manual para producción, Istio (mTLS), cobertura en el dashboard | **Este repositorio** |

---

## 1. Arquitectura

```
 git push a main
       │
       ▼
┌──────────────────────────── GitHub Actions ────────────────────────────┐
│ 0. Políticas de cumplimiento (auditar.py + Gitleaks)                   │
│        ▼                                                               │
│ 1. Build y pruebas (JUnit 5 + Mockito + JaCoCo)                        │
│        ├──► 2. SonarCloud (Quality Gate)                               │
│        └──► 3. Snyk (dependencias vulnerables)                         │
│                    ▼  (si 0, 1, 2 y 3 pasan)                           │
│ 4. Imagen Docker: Hadolint → build → Trivy → Docker Hub (tag = SHA)    │
│        ▼                                                               │
│ 5. STAGING: despliegue en ms-vehiculos-staging + 10 pruebas de        │
│    aceptación contra la API real                                       │
│        ▼                                                               │
│ 6. PRODUCCIÓN (requiere aprobación manual): RollingUpdate + rollback   │
│        ▼                                                               │
│ 7. Métricas del pipeline → CloudWatch (siempre, aunque algo falle)     │
└────────────────────────────────────────────────────────────────────────┘
                     │
                     ▼
 AWS EC2 (Ubuntu, t3.medium) ── k3s
   Ingress (Traefik, puerto 80) → Service → 2 pods [ms-vehiculos | Envoy] (HPA 2-4)
                                               └──mTLS──► Service mysql → pod [MySQL | Envoy] + disco (PVC)
   Istio (istiod): sidecars Envoy, mTLS estricto para MySQL y métricas de la malla
   Agente CloudWatch + scripts cron ──► CloudWatch: logs, métricas, alarmas, dashboard ──► SNS (correo)
```

Si **cualquier etapa falla, las siguientes no se ejecutan** (`needs:` en el workflow):
nada llega a producción sin pasar las políticas, las pruebas y los controles de calidad y seguridad.

## 2. Estructura del repositorio

| Archivo / carpeta | Para qué sirve |
|---|---|
| `src/` | Código del microservicio y pruebas unitarias |
| `Dockerfile` | Imagen multi-stage: compila y prueba con Maven, ejecuta con JRE liviano y usuario no root |
| `docker/maven-settings.xml` | Espejo de Maven Central para el build de la imagen (evita el error 429) |
| `k8s/` | Manifiestos de Kubernetes: namespace, MySQL + PVC, Deployment, Service, Ingress, HPA e Istio (`istio.yaml`) |
| `deploy/deploy-k8s.sh` | Despliegue en k3s (`ENTORNO=staging` o `produccion`) con espera del rollout y **rollback automático** |
| `deploy/pruebas-aceptacion.sh` | 10 pruebas de aceptación contra la API real en staging |
| `istio/instalar-istio.sh` | Instala Istio (perfil minimal) en k3s |
| `monitoreo/` | Agente de CloudWatch, métricas propias, alarmas, dashboard y generador de tráfico |
| `politicas/auditar.py` | Políticas de cumplimiento como código (etapa 0 del pipeline) |
| `.github/workflows/ci-cd.yml` | Pipeline CI/CD completo (etapas 0 a 7) |
| `.github/dependabot.yml` | Actualización automática de dependencias |
| `docker-compose.yml`, `deploy/deploy.sh` | Despliegue de la EP2 con Docker Compose (también sirve para correr en local) |

## 3. Convenciones del repositorio

**Modelo de trabajo: trunk-based development.** Todo se integra en `main`, que siempre está
desplegable. El control de calidad lo hace el pipeline en cada push (políticas, pruebas,
SonarCloud, Snyk, Trivy y pruebas de aceptación), y producción requiere aprobación.

| Tema | Convención |
|---|---|
| Rama principal | `main`. Protegida con un ruleset: no se puede borrar ni hacer force push |
| Ramas cortas | Las crea Dependabot (`dependabot/...`) para actualizar dependencias; entran por Pull Request |
| Pull Requests | Corren las etapas 0 a 4 (sin desplegar). Se aceptan solo si el pipeline está en verde; se cierran si cambian una versión mayor (por ejemplo, Java 25 → 27) |
| Commits | Formato *Conventional Commits*: `tipo(área): resumen` y una descripción del porqué con un segundo `-m` |
| Tipos de commit | `feat` funcionalidad · `fix` corrección · `ci` pipeline · `docs` documentación · `chore` mantenimiento |
| Despliegue | Solo desde `main`, pasando por staging y con aprobación del environment `produccion` |
| Secretos | Solo en GitHub Secrets o en Secrets de Kubernetes, nunca en commits (lo revisan P9, P11, P12 y Gitleaks) |

Ejemplo de commit:

```bash
git commit -m "fix(istio): detectar sidecars nativos" \
  -m "Istio 1.32 inyecta el proxy como sidecar nativo (initContainers). El recolector y el despliegue ahora lo buscan en containers e initContainers."
```

## 4. Pipeline CI/CD

| Etapa | Qué hace | Si falla |
|---|---|---|
| **0. Políticas** | Audita 17 políticas (ver sección 8) y busca secretos con **Gitleaks** | Se detiene todo |
| **1. Build y pruebas** | `mvn verify`: 10 pruebas JUnit 5 + Mockito, cobertura JaCoCo (≈ 82 %) | Se detiene |
| **2. SonarCloud** | Bugs, vulnerabilidades, code smells, cobertura. `qualitygate.wait=true` | Se detiene |
| **3. Snyk** | Dependencias con vulnerabilidades altas o críticas | Se detiene |
| **4. Imagen Docker** | Hadolint → build (las pruebas vuelven a correr dentro) → **Trivy** (CRITICAL) → Docker Hub | La imagen no se publica |
| **5. Staging + aceptación** | Despliega en el namespace `ms-vehiculos-staging` y corre 10 pruebas contra la API real (crear, buscar, actualizar, eliminar, errores 400/404/409) | No pasa a producción |
| **6. Producción** | **Requiere aprobación** (environment `produccion`). Aplica en k3s la imagen del **commit exacto** | Rollback automático |
| **7. Métricas** | Envía a CloudWatch: ejecuciones, éxitos, fallos, duración, lead time y **cobertura** | No bloquea |

Se ejecuta en cada **push a `main`** (todas las etapas) y en cada **Pull Request** (etapas 0 a 4,
sin desplegar). También se puede correr a mano (`workflow_dispatch`). Los PR de Dependabot se saltan SonarCloud y Snyk porque GitHub no les entrega secrets.

### Secrets

| Secret | Uso |
|---|---|
| `SONAR_TOKEN` · `SNYK_TOKEN` | Análisis de calidad y seguridad |
| `DOCKERHUB_USERNAME` · `DOCKERHUB_TOKEN` | Publicar la imagen |
| `EC2_HOST` | IP pública de la EC2 (cambia al reiniciar el Learner Lab) |
| `EC2_SSH_KEY` | Llave privada SSH (ed25519) para conectarse a la EC2 |
| `DB_PASSWORD` | Clave de MySQL. En Kubernetes se guarda en el Secret `mysql-secret` |

Ningún token ni clave está escrito en el código. En la EC2, CloudWatch usa el **rol IAM de la
instancia** (`LabInstanceProfile`), sin claves de AWS.

## 5. Contenedores y pruebas

- **Dockerfile multi-stage:** `maven:3.9-eclipse-temurin-25` compila y corre las pruebas;
  la imagen final `eclipse-temurin:25-jre-alpine` solo lleva el JRE y el `.jar`.
- Usuario **no root** (`USER 10001`), `HEALTHCHECK` a `/actuator/health`, JVM limitada al
  75 % de la memoria del contenedor.
- Imagen en **Docker Hub** con dos etiquetas: **SHA corto del commit** (trazabilidad y rollback) y `latest`.
- **10 pruebas unitarias** sobre `VehiculoService`: listar, buscar, crear, actualizar, eliminar
  y errores (404 vehículo inexistente, 409 patente duplicada).

## 6. Orquestación con Kubernetes (k3s)

| Recurso | Detalle |
|---|---|
| `Namespace` | `ms-vehiculos`: todo el proyecto separado del resto del clúster |
| `Deployment ms-vehiculos` | **2 réplicas**, `RollingUpdate` con `maxUnavailable: 0` (sin caída), startup/readiness/liveness probes en `/actuator/health`, límites 750m CPU / 512 Mi |
| `Service` + `Ingress` | Traefik publica la app en el puerto 80 y **balancea** entre los pods |
| `HorizontalPodAutoscaler` | Escala de **2 a 4 pods** si la CPU promedio supera el 70 % |
| `Deployment mysql` + `PVC` | MySQL 8.0 con disco persistente de 2 Gi (los datos sobreviven a reinicios), estrategia `Recreate`, usuario no root (uid 999) |
| `Secret mysql-secret` | Clave de la BD; lo crea el pipeline desde GitHub Secrets |

**Despliegue con rollback:** `deploy-k8s.sh` reemplaza `IMAGE_PLACEHOLDER` por la imagen del
commit, aplica los manifiestos y espera `kubectl rollout status`. Si los pods nuevos no quedan
sanos en 5 minutos, ejecuta `kubectl rollout undo` y el pipeline falla: producción sigue con la
versión anterior.

```bash
kubectl -n ms-vehiculos get pods,svc,ingress,hpa      # estado
kubectl -n ms-vehiculos rollout history deploy/ms-vehiculos
kubectl -n ms-vehiculos rollout undo deploy/ms-vehiculos   # volver a la versión anterior
```

### Staging, pruebas de aceptación y aprobación

Antes de producción, la etapa 5 despliega la misma imagen en el namespace
**`ms-vehiculos-staging`** (1 réplica, su propia base de datos, sin Ingress ni HPA) y ejecuta
`deploy/pruebas-aceptacion.sh`: salud, listar, crear (201), buscar, datos guardados correctos,
patente duplicada (409), datos inválidos (400), actualizar, eliminar (204) y vehículo eliminado (404).
Si una falla, el pipeline se detiene. La etapa 6 usa el environment **`produccion`** con
revisores obligatorios: el despliegue espera una **aprobación manual** en GitHub. Después de
desplegar en producción, staging se apaga para liberar memoria en la EC2.

### Istio (malla de servicios)

Istio (perfil *minimal*, instalado con `istio/instalar-istio.sh`) agrega un proxy **Envoy**
como sidecar a cada pod del namespace `ms-vehiculos` (por eso los pods muestran `2/2`).
`istiod` configura los proxies y reparte los certificados.

- **mTLS automático** entre los pods de la malla.
- **mTLS STRICT para MySQL** (`k8s/istio.yaml`): la base de datos solo acepta conexiones
  cifradas y autenticadas de la app. Un pod fuera de la malla es rechazado.
- **Métricas** de los sidecars (peticiones, conexiones mTLS, bytes) enviadas a CloudWatch (W9).

```bash
istioctl proxy-status                       # pods conectados a istiod
kubectl run prueba-sin-malla --rm -it --restart=Never --image=mysql:8.0 -- \
  mysqladmin --connect-timeout=5 -h mysql.ms-vehiculos ping   # rechazado por mTLS
```

## 7. Monitoreo y observabilidad (CloudWatch)

**Recolección** (se instala con `sudo bash monitoreo/instalar-cloudwatch.sh`):

| Fuente | Qué envía | Frecuencia |
|---|---|---|
| Agente de CloudWatch | Logs de los pods (`/doy0101/ms-vehiculos`), memoria y disco de la EC2 | continuo |
| `disponibilidad.sh` (cron) | `Disponibilidad` (1/0) y `TiempoRespuesta` del health check | 1 min |
| `metricas-app.py` (cron) | Pods listos/deseados, peticiones, códigos HTTP, latencia (promedio y p99), peticiones por pod, conexiones MySQL, métricas de Istio | 1 min |
| Etapa 7 del pipeline | Ejecuciones, éxitos, fallos, duración, lead time y cobertura | cada ejecución |

La latencia y los códigos HTTP salen del **access log de Tomcat** de cada pod
(`%h %l %u %t "%r" %s %b %{ms}T`), excluyendo los health checks.

### Dashboard `DOY0101-ms-vehiculos-Hernandez-Abarca`

| Widget | Métrica |
|---|---|
| W1 - CPU y memoria del servidor | `CPUUtilization` (EC2) y `mem_used_percent` (agente) |
| W2 - Pods en ejecución vs deseados | `PodsListos` / `PodsDeseados` |
| W3 - Red (bytes recibidos y enviados) | `NetworkIn` / `NetworkOut` |
| W4 - Peticiones recibidas | `Peticiones` por minuto |
| W5 - Latencia de respuesta (promedio y p99) | `LatenciaApp` Average y p99 |
| W6 - Códigos HTTP (2xx, 4xx, 5xx) | `HTTP2xx`, `HTTP4xx`, `HTTP5xx` |
| W7 - Tráfico Ingress → pods | `PeticionesPod` por pod (muestra el balanceo) |
| W8 - Conexiones activas y nuevas (MySQL) | `ConexionesActivas`, `ConexionesNuevas` |
| W9 - Malla de servicios (Istio) | `MallaPeticiones`, `MallaConexionesMTLS`, `MallaBytesMySQL`, `PodsEnMalla` |
| Disponibilidad y errores | Disponibilidad, errores en logs, disco |
| Pipeline CI/CD | Ejecuciones / exitosas / fallidas, duración, lead time y **cobertura de pruebas** |

### Alarmas (avisan por correo con SNS)

| Alarma | Condición |
|---|---|
| `ms-vehiculos-caida` | `/actuator/health` no responde por 2 minutos |
| `ms-vehiculos-pods-caidos` | Menos de 2 pods listos por 3 minutos |
| `ms-vehiculos-lento` | Tiempo de respuesta promedio > 1 s por 3 minutos |
| `ms-vehiculos-errores-5xx` | 3 o más respuestas 5xx en 5 minutos |
| `ms-vehiculos-errores-4xx` | 50 o más respuestas 4xx en 5 minutos |
| `ms-vehiculos-errores` | 5 o más líneas `ERROR` en los logs en 5 minutos |
| `ms-vehiculos-cpu-alta` | CPU de la EC2 > 80 % por 10 minutos |
| `ms-vehiculos-memoria-alta` | Memoria de la EC2 > 85 % por 10 minutos |
| `ms-vehiculos-fuera-de-malla` | Menos de 3 pods con sidecar de Istio por 5 minutos |

Se crean con `bash monitoreo/crear-alarmas-dashboard.sh <correo>`. Para ver el dashboard con
datos: `bash monitoreo/generar-trafico.sh 5`.

## 8. Políticas de cumplimiento (policy as code)

La **etapa 0** ejecuta `politicas/auditar.py` (17 revisiones de 12 políticas). Si una política no se cumple, el pipeline se
detiene antes de compilar:

| # | Política |
|---|---|
| P1 | Dockerfile multi-stage |
| P2 | Imágenes base con versión fija (sin `:latest`) |
| P3 | El contenedor no corre como root |
| P4 | Dockerfile con `HEALTHCHECK` |
| P5 | Todos los contenedores de Kubernetes con límites de CPU y memoria |
| P6 | Todos los contenedores con `readinessProbe` |
| P7 | Imágenes de Kubernetes con versión |
| P8 | Sin contenedores privilegiados ni `hostNetwork` |
| P9 | Claves desde un `Secret`, nunca escritas en el YAML |
| P10 | ms-vehiculos con `livenessProbe` y 2 o más réplicas |
| P11 | El archivo `.env` no está en el repositorio |
| P12 | Sin llaves privadas en el repositorio |

Además, **Gitleaks** revisa todo el historial de Git buscando tokens o claves filtradas.
En GitHub, la rama `main` está protegida con un **ruleset** (no se puede borrar ni hacer force push) y el
environment `produccion` exige **aprobación** antes de desplegar.

## 9. Trazabilidad: del commit a producción

| Paso | Dónde se ve |
|---|---|
| Commit | Historial de GitHub |
| Ejecución del pipeline | Pestaña **Actions** (SHA, resumen con políticas, cobertura y resultado) |
| Análisis de calidad | SonarCloud (SHA del análisis) |
| Imagen | Docker Hub, etiqueta = SHA corto |
| Versión en producción | `kubectl -n ms-vehiculos rollout history` (change-cause = SHA) |
| Lead time y resultado | Dashboard de CloudWatch, sección Pipeline |

## 10. Problemas reales y cómo se resolvieron

| Problema | Causa | Solución |
|---|---|---|
| Snyk encontró 6 vulnerabilidades (2 críticas) | Versiones antiguas de Jackson y Spring | Spring Boot 4.0.10 y springdoc 3.2.1 |
| MySQL no arrancaba en k3s (CPU al 100 %) | El motor containerd de k3s dejaba trabado el cambio de usuario (`gosu`) | MySQL como usuario no root (uid 999) y k3s con `--docker` |
| Etapa 4 falló con `429 Too Many Requests` | Maven Central limita descargas desde GitHub Actions | Espejo de Maven Central en Google Cloud (`docker/maven-settings.xml`) |
| `Permission denied (publickey)` en el despliegue | La llave del secret no era de esa EC2 | Llave ed25519 generada en la EC2 |
| Docker rechazaba el nombre de la imagen | Usuario de Docker Hub con mayúsculas en el secret | Usuario en minúsculas |
| SonarCloud detuvo el pipeline | `pip install` sin versión fija en la etapa 0 | `pyyaml==6.0.3` con `--only-binary` |
| `istioctl proxy-status` fallaba | k3s con Docker necesita `socat` para el port-forward | `apt-get install socat` |
| El W9 de Istio no mostraba datos | Istio 1.32 usa *sidecars nativos* (`initContainers`) | Buscar el proxy en `containers` e `initContainers` |

## 11. Evidencias

| | |
|---|---|
| Pipeline EV3 (etapas 0 a 6) | ![](docs/img/pipeline-ev3-completo.png) |
| Pipeline EFT (etapas 0 a 7) | ![](docs/img/pipeline-eft-completo.png) |
| Pruebas de aceptación en staging | ![](docs/img/pruebas-aceptacion.png) |
| Environment `produccion` con aprobación | ![](docs/img/environment-produccion.png) |
| Producción esperando aprobación | ![](docs/img/aprobacion-produccion.png) |
| Pipeline detenido por una política | ![](docs/img/pipeline-politica-falla.png) |
| Pods, Service, Ingress y HPA | ![](docs/img/k8s-pods.png) |
| API funcionando | ![](docs/img/api-health-k8s.png) |
| Logs en CloudWatch | ![](docs/img/cloudwatch-logs.png) |
| Dashboard (W1-W6) | ![](docs/img/dashboard-1.png) |
| Dashboard (W7, W8, pipeline) | ![](docs/img/dashboard-2.png) |
| Alarmas creadas y en OK | ![](docs/img/alarmas-ok.png) |
| Alarma de caída en ALARM | ![](docs/img/alarma-caida.png) |
| Correo de la alarma (SNS) | ![](docs/img/alarma-correo.png) |
| Ruleset de `main` | ![](docs/img/ruleset-main.png) ![](docs/img/ruleset-main2.png) |
| Istio instalado | ![](docs/img/istio-instalado.png) |
| Pods con sidecar (2/2) y proxy-status | ![](docs/img/istio-pods-2de2.png) |
| mTLS: pod fuera de la malla rechazado | ![](docs/img/istio-mtls-rechazo.png) |
| Dashboard: W9 Istio | ![](docs/img/dashboard-istio.png) |
| Dashboard: cobertura de pruebas | ![](docs/img/dashboard-cobertura.png) |

## 12. Uso de Inteligencia Artificial

Se utilizó **Claude (Anthropic)** como apoyo para: explicar paso a paso la configuración de
GitHub Actions, Kubernetes (k3s), CloudWatch y AWS; proponer borradores de los archivos de
configuración y scripts (workflow, manifiestos de Kubernetes, scripts de monitoreo, alarmas,
dashboard, auditoría de políticas, staging con pruebas de aceptación e Istio), que el equipo revisó, probó en AWS y ajustó; interpretar
los logs de error del pipeline y del clúster; y apoyar la redacción de las secciones técnicas
de este README.
Las conclusiones, justificaciones técnicas y reflexiones fueron escritas por el equipo, sin IA,
según las indicaciones de la evaluación. Referencia: https://bibliotecas.duoc.cl/ia

## 13. Conclusiones y reflexiones
En esta evaluación, tras haber realizado el repositorio completo, nos dimos cuenta de que es complejo hacer que funcione correctamente con la menor cantidad de errores, las alarmas  también son bastante útiles, ya que envía la alerta inmediatamente al correo, también nos costó entender cómo leer los Dashboards de CloudWatch, pero, con los recursos del curso, internet y la misma IA, logramos entenderlo con mayor profundidad y pudimos resolverlo.

### Reflexión de Diego Hernández
Fui capaz de arreglar errores de las instancias, del servidor, alarmas, y Dashboards, al igual que de los problemas de escritura, como de los secretos que en más de una ocasión el error estaba ahí mismo y no lo podía ver, haciendo que me quedara estancado en lo mismo por horas. Y mi conclusión es que me falta aprender más sobre cómo leer gráficos y seguir instrucciones.

### Reflexión de Jorge Abarca
Si bien el curso fue más práctico que teorico, ya que fué un curso más centrado en seguir un paso a paso, logré conocer y comprender en ambitos generales herramientas y/o sistemas que antes no conocia, creo que tal vez no terminé el curso con un dominio total del contenido pero si con las bases o incluso algo mas que las bases para poder trabajar en conjunto con la misma IA (paso a paso) y recursos de internet, buscando y/o pidiendo exactamente lo que necesito sin la necesidad de conocer los comandos de memoria.
