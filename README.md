# Registro de productos LP | EFT CCY0010

Aplicación Flask sobre EC2, RDS MySQL Multi-AZ y Amazon S3.

## Archivos
- user-data-eft-lp.sh: script de arranque de la plantilla EC2 (contiene la aplicación Flask).
- estilos.css: recurso estático cargado en S3.
- Diagrama_Arquitectura_EFT_LP.drawio: diagrama editable.

## Despliegue
Configurar VPC con 2 AZ, subredes públicas para ALB/EC2 y privadas para RDS. Crear el bucket privado y cargar estilos.css. Crear RDS MySQL con base productos y guardar su contraseña en SSM SecureString /eft-lp/db-password. Asociar perfil IAM con permisos de lectura de S3 y SSM, y adaptar DB_HOST y BUCKET del script a los recursos propios. Cargar el script como user data en una plantilla Amazon Linux 2023. Crear Target Group HTTP/80, health /health, ALB público y ASG 2–3. No guardar credenciales en el repositorio.

## Alcance
Prueba académica HTTP; para producción agregar HTTPS, usuario de aplicación limitado y políticas IAM específicas. El código corresponde al script utilizado en la práctica.
