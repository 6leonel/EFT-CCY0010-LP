#!/bin/bash
set -euo pipefail
export AWS_DEFAULT_REGION=us-east-1

# Instalar dependencias de la aplicación
dnf install -y python3-pip
install -d -m 0755 /opt/eft-lp
python3 -m venv /opt/eft-lp/venv
/opt/eft-lp/venv/bin/pip install --no-cache-dir flask gunicorn boto3 'PyMySQL[rsa]'
curl -fsSL --retry 5 https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem -o /opt/eft-lp/rds-ca.pem
id eftapp >/dev/null 2>&1 || useradd --system --no-create-home --shell /sbin/nologin eftapp

cat > /opt/eft-lp/app.py <<'PY'
from flask import Flask, request, render_template_string, redirect, url_for, Response, abort
import boto3
import pymysql
import socket
from decimal import Decimal, InvalidOperation
from functools import lru_cache

app = Flask(__name__)
app.config['MAX_CONTENT_LENGTH'] = 8192
REGION = 'us-east-1'
DB_HOST = 'rds-eft-lp.cjjvjxsoqtai.us-east-1.rds.amazonaws.com'
BUCKET = 'eft-web-lp-2026'
ssm = boto3.client('ssm', region_name=REGION)
s3 = boto3.client('s3', region_name=REGION)

@lru_cache(maxsize=1)
def password():
    return ssm.get_parameter(Name='/eft-lp/db-password', WithDecryption=True)['Parameter']['Value']

def connect():
    return pymysql.connect(host=DB_HOST, port=3306, user='admin',
        password=password(), database='productos', charset='utf8mb4',
        ssl_ca='/opt/eft-lp/rds-ca.pem', ssl_verify_cert=True,
        ssl_verify_identity=True, connect_timeout=8, read_timeout=10,
        write_timeout=10, autocommit=True)

PAGE = '''<!doctype html><html lang="es"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Inventario LP - AWS</title><link rel="stylesheet" href="/estilos.css">
</head><body><main><h1>Registro de productos LP</h1>
<p>Soluciones Cloud | AWS Academy | EFT</p>
<p>Servidor EC2: {{ host }}</p><p>Base de datos RDS: {{ estado }}</p>
{% if error %}<p>{{ error }}</p>{% endif %}
<form method="post"><label>Producto <input name="nombre" required maxlength="120"></label>
<label>Precio CLP <input name="precio" type="number" min="0" max="999999999" step="1" required></label>
<button type="submit">Registrar producto</button></form>
<h2>Productos registrados</h2><table><thead><tr><th>ID</th><th>Producto</th><th>Precio CLP</th></tr></thead>
<tbody>{% for p in productos %}<tr><td>{{ p[0] }}</td><td>{{ p[1] }}</td><td>{{ p[2] }}</td></tr>{% endfor %}</tbody></table>
<p>Recursos estáticos: Amazon S3 | Alta disponibilidad: ALB + ASG + RDS Multi-AZ</p>
</main></body></html>'''

@app.get('/health')
def health():
    return 'OK', 200

@app.get('/estilos.css')
def styles():
    try:
        obj = s3.get_object(Bucket=BUCKET, Key='estilos.css')
        return Response(obj['Body'].read(), mimetype='text/css', headers={'Cache-Control': 'public, max-age=300'})
    except Exception:
        app.logger.exception('No se pudo leer el CSS desde S3')
        abort(503)

@app.route('/', methods=['GET','POST'])
def index():
    error = None
    rows = []
    estado = 'Conectada'
    status = 200
    try:
        with connect() as db:
            with db.cursor() as cur:
                cur.execute('CREATE TABLE IF NOT EXISTS inventario (id INT AUTO_INCREMENT PRIMARY KEY, nombre VARCHAR(120) NOT NULL, precio DECIMAL(12,0) NOT NULL)')
                if request.method == 'POST':
                    nombre = request.form.get('nombre', '').strip()
                    try:
                        precio = Decimal(request.form.get('precio', ''))
                        if not nombre or len(nombre) > 120 or not precio.is_finite() or precio < 0 or precio > 999999999 or precio != precio.to_integral_value():
                            raise ValueError()
                    except (InvalidOperation, ValueError):
                        abort(400, 'Datos de producto invalidos')
                    cur.execute('INSERT INTO inventario(nombre,precio) VALUES (%s,%s)', (nombre, precio))
                    return redirect(url_for('index'), code=303)
                cur.execute('SELECT id,nombre,precio FROM inventario ORDER BY id DESC LIMIT 100')
                rows = cur.fetchall()
    except pymysql.MySQLError:
        app.logger.exception('Error de conexion a RDS o SSM')
        estado = 'No disponible'
        error = 'No se pudo acceder a la base de datos.'
        status = 503
    except Exception as exc:
        from botocore.exceptions import BotoCoreError, ClientError
        if not isinstance(exc, (BotoCoreError, ClientError)):
            raise
        app.logger.exception('Error de acceso a AWS')
        estado = 'No disponible'
        error = 'No se pudo acceder a la configuracion de AWS.'
        status = 503
    return render_template_string(PAGE, productos=rows, host=socket.gethostname(), estado=estado, error=error), status
PY

cat > /etc/systemd/system/eft-lp.service <<'UNIT'
[Unit]
Description=Sitio web EFT LP
After=network-online.target
Wants=network-online.target
[Service]
User=eftapp
Group=eftapp
WorkingDirectory=/opt/eft-lp
Environment=AWS_DEFAULT_REGION=us-east-1
Environment=PYTHONDONTWRITEBYTECODE=1
ExecStart=/opt/eft-lp/venv/bin/gunicorn --workers 2 --bind 0.0.0.0:80 --timeout 40 app:app
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now eft-lp.service
