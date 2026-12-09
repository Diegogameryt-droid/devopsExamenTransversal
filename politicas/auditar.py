#!/usr/bin/env python3
# =====================================================================
#  Politicas de cumplimiento (policy as code) - ms-vehiculos (EV3)
#  Lo ejecuta la etapa 0 del pipeline. Si UNA politica no se cumple,
#  termina con error y el pipeline se DETIENE (nada se construye ni
#  se despliega).
#  Uso local:  python3 politicas/auditar.py
# =====================================================================
import glob, re, subprocess, sys
import yaml

resultados = []  # (politica, cumple, detalle)


def politica(nombre, cumple, detalle=""):
    resultados.append((nombre, bool(cumple), detalle))


# ---------------- Dockerfile ----------------
docker = open("Dockerfile", encoding="utf-8").read()
froms = re.findall(r"^FROM\s+(\S+)", docker, re.M)
users = re.findall(r"^USER\s+(\S+)", docker, re.M)
politica("P1 Dockerfile multi-stage (imagen final sin Maven ni codigo)", len(froms) >= 2,
         f"{len(froms)} etapas")
politica("P2 Imagenes base con version fija (sin :latest)",
         all(":" in f and not f.endswith(":latest") for f in froms), ", ".join(froms))
politica("P3 El contenedor NO corre como root (USER)",
         bool(users) and users[-1] not in ("root", "0"), f"USER {users[-1] if users else '-'}")
politica("P4 Dockerfile con HEALTHCHECK", re.search(r"^HEALTHCHECK", docker, re.M), "")

# ---------------- Manifiestos de Kubernetes ----------------
contenedores = []
for archivo in sorted(glob.glob("k8s/*.yaml")):
    for doc in yaml.safe_load_all(open(archivo, encoding="utf-8")):
        if doc and doc.get("kind") == "Deployment":
            spec = doc["spec"]["template"]["spec"]
            for c in spec.get("containers", []):
                contenedores.append((doc["metadata"]["name"], c, spec))

for dep, c, spec in contenedores:
    nombre = f"{dep}/{c['name']}"
    lim = c.get("resources", {}).get("limits", {})
    politica(f"P5 [{nombre}] limites de CPU y memoria", "cpu" in lim and "memory" in lim,
             f"{lim.get('cpu', '-')} / {lim.get('memory', '-')}")
    politica(f"P6 [{nombre}] readinessProbe definida", "readinessProbe" in c, "")
    img = c.get("image", "")
    politica(f"P7 [{nombre}] imagen con version (sin :latest)",
             ":" in img or img == "IMAGE_PLACEHOLDER", img)
    sc = c.get("securityContext", {})
    politica(f"P8 [{nombre}] sin modo privilegiado ni hostNetwork",
             not sc.get("privileged") and not spec.get("hostNetwork"), "")
    malas = [e["name"] for e in c.get("env", [])
             if re.search(r"PASSWORD|TOKEN|SECRET", e["name"]) and "value" in e]
    politica(f"P9 [{nombre}] claves desde un Secret (no escritas en el YAML)", not malas,
             ", ".join(malas))

app = [c for d, c, _ in contenedores if d == "ms-vehiculos"]
politica("P10 ms-vehiculos con livenessProbe y 2 o mas replicas",
         app and "livenessProbe" in app[0] and
         yaml.safe_load(open("k8s/ms-vehiculos.yaml").read().split("---")[0])["spec"]["replicas"] >= 2, "")

# ---------------- Repositorio ----------------
seguimiento = subprocess.run(["git", "ls-files"], capture_output=True, text=True).stdout.split()
politica("P11 Archivo .env NO esta en el repositorio", ".env" not in seguimiento, "")
llaves = [f for f in seguimiento if f.endswith((".pem", ".key", "id_rsa", "id_ed25519"))]
politica("P12 Sin llaves privadas en el repositorio", not llaves, ", ".join(llaves))

# ---------------- Reporte ----------------
ancho = max(len(r[0]) for r in resultados)
print("\n  POLITICAS DE CUMPLIMIENTO - ms-vehiculos\n  " + "=" * (ancho + 16))
for nombre, ok, detalle in resultados:
    print(f"  {'OK   ' if ok else 'FALLA'}  {nombre.ljust(ancho)}  {detalle}")
fallas = [r for r in resultados if not r[1]]
print(f"\n  Resultado: {len(resultados) - len(fallas)}/{len(resultados)} politicas cumplidas")
if fallas:
    print("  ❌ Hay politicas que NO se cumplen: el pipeline se DETIENE.\n")
    sys.exit(1)
print("  ✅ Todas las politicas se cumplen.\n")
