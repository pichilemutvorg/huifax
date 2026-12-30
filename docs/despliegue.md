# Despliegue y operación

Cómo instalar HUIFAX en un servidor, mantenerlo al día y recuperarlo si algo
falla. La instalación soportada es **Debian 13 con FrankenPHP, detrás de un
proxy inverso que entrega HTTPS** (ver [decisiones.md](decisiones.md)). Los
scripts están en `deploy/`.

Los ejemplos usan `huifax.example.org` y `10.0.0.5` (la dirección del proxy):
reemplázalos por los de tu instancia. Los datos propios de un despliegue
(dominios, direcciones, claves) no van en el repositorio.

## Cómo queda armado

```
CasparCG / navegador ──HTTPS──▶ proxy inverso ──HTTP :80──▶ servidor HUIFAX
                                (certificado)               FrankenPHP + SQLite
```

| Qué | Dónde |
|---|---|
| Aplicación | `/srv/huifax` (usuario `frankenphp`) |
| Configuración de la instancia | `/srv/huifax/.env` |
| Base de datos | `/srv/huifax/database/database.sqlite` |
| Imágenes subidas e íconos del clima | `/srv/huifax/storage/app/public` |
| Registro de la aplicación | `/srv/huifax/storage/logs/laravel-AAAA-MM-DD.log` (14 días) |
| Servidor web | servicio `frankenphp`, configuración en `/etc/frankenphp/Caddyfile` |
| Tareas programadas (clima cada 30 min) | servicio `huifax-scheduler` |
| Respaldo diario | `huifax-backup.timer`, archivos en `/var/backups/huifax` |

No hace falta cron ni un worker de colas.

## Requisitos

- Un servidor o contenedor con **Debian 13** recién instalado y acceso de
  root. En Proxmox sirve un CT sin privilegios. Mínimo 1 GB de RAM (2 GB
  recomendado: compilar los assets es lo que más consume) y 4 GB de disco,
  más lo que ocupen las fotografías.
- Salida a internet (paquetes, GitHub y la fuente del clima).
- Un **proxy inverso** con un certificado que el navegador de la emisión
  acepte (por ejemplo, Let's Encrypt), y un nombre de dominio que apunte a él.
  Sin HTTPS la pantalla funciona, pero no arranca sin conexión: el Service
  Worker exige un contexto seguro.
- Que la hora del servidor esté sincronizada.

## Instalación

En el servidor, como root:

```sh
apt-get update && apt-get install -y curl
curl -fsSL https://raw.githubusercontent.com/pichilemutvorg/huifax/main/deploy/install.sh -o install.sh
# Revisa el script antes de ejecutarlo.
HUIFAX_URL=https://huifax.example.org HUIFAX_PROXY_IP=10.0.0.5 bash install.sh
```

Tarda unos minutos. El script instala FrankenPHP (PHP 8.5) con las
extensiones necesarias, Node y Composer; clona el repositorio; crea el `.env`
de producción con su clave; compila los assets; migra la base de datos y deja
los servicios activos.

Variables que acepta:

| Variable | Para qué | Por defecto |
|---|---|---|
| `HUIFAX_URL` | Dirección pública, sin barra final. **Obligatoria.** | — |
| `HUIFAX_PROXY_IP` | Dirección del proxy inverso; solo a él se le creen las cabeceras `X-Forwarded-*`. | Todas las redes privadas |
| `HUIFAX_TIMEZONE` | Zona horaria de la instancia. | `America/Santiago` |
| `HUIFAX_DIR` | Carpeta de instalación (fuera de `/home` y `/root`). | `/srv/huifax` |
| `HUIFAX_REPO` | Repositorio desde el que se instala; cámbialo si usas una versión modificada. | El repositorio oficial |
| `HUIFAX_REF` | Rama que sigue la instalación. | `main` |

Se puede volver a ejecutar sin riesgo, por ejemplo para cambiar la dirección
pública o la del proxy: conserva la clave, la base de datos y el contenido.
Sí reemplaza `/etc/frankenphp/Caddyfile` por la versión del repositorio.

### Primer administrador

```sh
cd /srv/huifax
runuser -u frankenphp -- php artisan make:filament-user
runuser -u frankenphp -- php artisan huifax:admin correo@example.org
```

Los comandos de `artisan` se ejecutan siempre como el usuario `frankenphp`,
para que los archivos que crean queden con el dueño correcto.

### Ajustes de la instancia

La zona horaria, el idioma y el locale de la pantalla están en
`/srv/huifax/.env` (ver `.env.example`). Después de editarlo:

```sh
cd /srv/huifax
runuser -u frankenphp -- php artisan optimize
systemctl restart frankenphp huifax-scheduler
```

Todo lo demás (marca, tema, contenido, diapositivas, radio) se edita en el
panel, en `/admin`.

## Proxy inverso

El proxy debe:

- reenviar a `http://<servidor HUIFAX>:80`;
- pasar las cabeceras `Host`, `X-Forwarded-For` y `X-Forwarded-Proto`. Con
  ellas la aplicación sabe que el sitio es HTTPS; si faltan, el panel carga
  sin estilos y las subidas fallan;
- aceptar cuerpos de al menos **32 MB**, para las fotografías.

**Nginx** (en Nginx Proxy Manager, el límite va en la pestaña *Advanced*):

```nginx
server {
    listen 443 ssl;
    server_name huifax.example.org;
    # ssl_certificate ...

    client_max_body_size 32m;

    location / {
        proxy_pass http://10.0.0.20:80;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

**Caddy** (envía las cabeceras por sí solo y no limita el cuerpo):

```caddyfile
huifax.example.org {
	reverse_proxy 10.0.0.20:80
}
```

Si el servidor de HUIFAX es alcanzable sin pasar por el proxy, indica
`HUIFAX_PROXY_IP` al instalar: así nadie más puede falsear esas cabeceras.

## En CasparCG

HUIFAX va en una capa del productor HTML y la radio en otra capa, con el
productor FFmpeg (el audio del productor HTML no llega al canal en CasparCG
2.5.1 para Linux; ver [decisiones.md](decisiones.md)):

```
PLAY 1-5 "https://radio.example.org/stream"
PLAY 1-10 [HTML] "https://huifax.example.org/"
```

La radio de la página queda desactivada en *Configuración → Audio*.

## Actualizar

```sh
bash /srv/huifax/deploy/update.sh
```

Trae la última versión de la rama, instala dependencias, compila los assets,
migra la base de datos, regenera las cachés, reinicia los servicios y
comprueba que la aplicación responda. Tarda menos de un minuto.

Durante el reinicio la pantalla sigue al aire con el contenido que ya tiene y
vuelve a consultar sola. Si la versión nueva cambia la pantalla, se verá en la
siguiente recarga diaria; para verla antes, vuelve a cargar la página en
CasparCG.

Conviene hacer un respaldo antes (`bash /srv/huifax/deploy/backup.sh`).

## Respaldos

Cada día a las 04:00 (hora del servidor) se guarda en `/var/backups/huifax`
un archivo `huifax-AAAAMMDD-HHMMSS.tar.gz` con la base de datos, las imágenes
subidas y el `.env`. Se conservan 14 días.

- Contienen la clave de la aplicación: solo root puede leerlos.
- Quedan **en el mismo servidor**. Cópialos a otro lugar, o incluye el
  contenedor en los respaldos de Proxmox, para no perderlos junto con él.
- `HUIFAX_BACKUP_DIR` y `HUIFAX_BACKUP_KEEP` cambian la carpeta y los días;
  se definen con `systemctl edit huifax-backup.service`
  (`Environment=HUIFAX_BACKUP_KEEP=30`).

### Restaurar

```sh
systemctl stop frankenphp huifax-scheduler
cd /srv/huifax
rm -f database/database.sqlite-wal database/database.sqlite-shm
tar -xzf /var/backups/huifax/huifax-AAAAMMDD-HHMMSS.tar.gz -C /tmp
install -o frankenphp -g frankenphp -m 0644 /tmp/database.sqlite database/database.sqlite
rm -rf storage/app/public && cp -a /tmp/public storage/app/public
chown -R frankenphp:frankenphp storage/app/public
# Solo en un servidor nuevo, para conservar la clave:
# install -o frankenphp -g frankenphp -m 0600 /tmp/env .env
systemctl start frankenphp huifax-scheduler
```

Para mover la instancia a otro servidor: instala HUIFAX en el nuevo y
restaura ahí el último respaldo, incluido el `.env`.

## Revisar el estado

| Qué | Cómo |
|---|---|
| ¿Responde la aplicación? | `curl -i http://127.0.0.1/up` (o `https://huifax.example.org/up` desde un monitor externo) |
| ¿Está conectada la pantalla? ¿Qué antigüedad tiene el pronóstico? | Escritorio del panel, *Estado del sistema* |
| Servicios | `systemctl status frankenphp huifax-scheduler huifax-backup.timer` |
| Registro del servidor web | `journalctl -u frankenphp -n 100` |
| Registro de las tareas programadas | `journalctl -u huifax-scheduler -n 100` |
| Errores de la aplicación | `tail -n 100 /srv/huifax/storage/logs/laravel-*.log` |
| Forzar la actualización del clima | `cd /srv/huifax && runuser -u frankenphp -- php artisan huifax:weather` |

## Problemas frecuentes

- **El panel se ve sin estilos, o el navegador avisa de contenido mixto.** El
  proxy no envía `X-Forwarded-Proto`, o su dirección no coincide con
  `TRUSTED_PROXIES` en el `.env`.
- **Una fotografía grande no sube (error 413).** Falta subir el límite de
  tamaño en el proxy.
- **La pantalla no arranca cuando el servidor está caído.** El Service Worker
  solo se activa sobre HTTPS con un certificado válido y después de una
  primera carga exitosa.
- **El pronóstico no se actualiza.** Revisa `huifax-scheduler` y que el
  servidor tenga salida a internet.
- **Cambié el `.env` y no pasa nada.** La configuración está en caché:
  ejecuta `php artisan optimize` y reinicia los servicios, como se indica
  arriba.

## Otros servidores web

HUIFAX es una aplicación Laravel estándar y corre también con Nginx y
PHP-FPM, sin los scripts de `deploy/`. En ese caso: PHP ≥ 8.4 con
`pdo_sqlite`, `intl` y `gd` o `imagick`; `public/.user.ini` ya ajusta los
límites de subida de PHP-FPM; el servidor web debe aceptar 32 MB
(`client_max_body_size`); y las tareas programadas necesitan
`php artisan schedule:work` como servicio, o `schedule:run` cada minuto en
cron.
