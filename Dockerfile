# ============================================================
# Dockerfile de ms-vehiculos (EV2 - IE1)
# Multi-stage: se compila y se prueba en una imagen con Maven,
# y la imagen final solo lleva el JRE y el .jar.
# ============================================================

# ---------- Etapa 1: BUILD + PRUEBAS (Maven + JDK 25) ----------
FROM maven:3.10.0-eclipse-temurin-27 AS build
WORKDIR /app

# Primero solo el pom.xml: si no cambian las dependencias,
# Docker reutiliza esta capa (cache) y el build es mas rapido
# Espejo de Maven Central (evita el error 429 de Maven Central en GitHub Actions)
COPY docker/maven-settings.xml /root/.m2/settings.xml
COPY pom.xml .
RUN mvn -B -q dependency:go-offline

# Luego el codigo fuente.
# "mvn verify" compila y CORRE LAS PRUEBAS UNITARIAS dentro del contenedor:
# si una prueba falla, la imagen no se construye.
COPY src ./src
RUN mvn -B verify

# ---------- Etapa 2: RUN (imagen final liviana) ----------
FROM eclipse-temurin:25-jre-alpine
WORKDIR /app

# Usuario sin privilegios (no se ejecuta como root)
RUN addgroup -S -g 10001 app && adduser -S -u 10001 -G app app

# Solo se copia el .jar desde la etapa de build (sin Maven ni codigo fuente)
COPY --from=build /app/target/*.jar app.jar
USER 10001

EXPOSE 9004

# Docker revisa cada 30 s que el microservicio responda
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
  CMD ["wget", "-q", "-O", "/dev/null", "http://localhost:9004/actuator/health"]

# La JVM usa como maximo el 75 % de la memoria asignada al contenedor
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-jar", "app.jar"]
