# CloudFront VPC Origins: una app sin una sola IP pública

Lab de AWS que sirve una aplicación alojada en subnets privadas (EC2 detrás de un ALB interno, sin NAT ni IPs públicas) exclusivamente a través de Amazon CloudFront usando VPC origins. Desde internet, el ALB no es alcanzable.
📝 Artículo paso a paso en dev.to: [CloudFront VPC Origins: publiqué una app sin una sola IP pública](https://dev.to/franciscojeg78/cloudfront-vpc-origins-publique-una-app-sin-una-sola-ip-publica-1lhc)

![Arquitectura del lab](diagram/arquitectura-vpc-origins.png)

> Lab con una sola instancia y HTTP entre CloudFront y el ALB. Sirve para entender el patrón de red, no es una arquitectura lista para producción.

## Flujo

1. El usuario abre la URL de CloudFront por HTTPS.
2. CloudFront envía la petición al VPC origin, que tiene una ENI administrada dentro de la subnet privada.
3. Desde esa ENI la petición llega al ALB interno por HTTP en el puerto 80.
4. El ALB la reenvía a la EC2, que no tiene IP pública y solo acepta tráfico del ALB.

La VPC tiene un Internet Gateway adjunto porque VPC origins lo exige, pero ninguna route table tiene una ruta hacia él.

## Contenido del repositorio

| Ruta | Qué contiene |
|---|---|
| `app/server.py` | Servidor web con la biblioteca estándar de Python: muestra instance ID, IP privada, AZ y los headers `Via` y `X-Forwarded-For`. Expone `/health` para el ALB |
| `app/user-data.sh` | User data de la EC2: escribe `server.py` y lo deja como servicio de systemd. No instala paquetes |
| `scripts/verify.sh` | Pruebas desde tu computador: CloudFront responde, el ALB resuelve a IPs privadas y no responde desde internet |
| `tests/` | Pruebas locales del servidor y del user data |
| `diagram/` | Diagrama en PNG y SVG |

## Requisitos

- Cuenta AWS con permisos para VPC, EC2, Elastic Load Balancing y CloudFront.
- Región `us-east-1`.
- `curl` y `nslookup` en tu computador.
- Todo se configura desde la consola. No se necesita CLI ni IaC.

## Setup resumido

El detalle de cada paso está en el artículo.

| Paso | Qué crear | Puntos que no hay que olvidar |
|---|---|---|
| 0 | AWS Budget | El ALB cobra por hora |
| 1 | VPC `10.20.0.0/16`, subnets `10.20.1.0/24` y `10.20.2.0/24`, Internet Gateway adjunto | Ninguna subnet en el AZ ID `use1-az3`. Sin rutas hacia el IGW |
| 2 | `lab-vpco-alb-sg` y `lab-vpco-web-sg` | ALB: HTTP desde la prefix list `com.amazonaws.global.cloudfront.origin-facing`. EC2: HTTP desde `lab-vpco-alb-sg` |
| 3 | EC2 `lab-vpco-web` | Sin IP pública, sin key pair, IMDSv2 obligatorio, `app/user-data.sh` como user data |
| 4 | Target group `lab-vpco-tg` y ALB interno `lab-vpco-alb` | Health check en `/health` |
| 5 | VPC origin `lab-vpco-origin` | HTTP only, puerto 80. Esperar **Deployed** |
| 6 | Distribución `lab-vpco` | Cache policy `CachingDisabled` |
| 7 | Endurecer `lab-vpco-alb-sg` | Reemplazar la prefix list por `CloudFront-VPCOrigins-Service-SG` |

## Validación

```bash
./scripts/verify.sh <tu-distribucion>.cloudfront.net <DNS-name-del-ALB>
```

| Prueba | Resultado esperado |
|---|---|
| Página de CloudFront | HTTP 200 con IP privada `10.20.1.x` y header `Via` de CloudFront |
| `nslookup` del ALB | IPs privadas `10.20.x.x` |
| `curl` directo al ALB | Timeout |
| Después del Paso 7 | CloudFront sigue respondiendo |

## Pruebas locales

```bash
python -m unittest discover tests
```

No necesitan AWS ni dependencias externas.

## Costos

Menos de USD 0.50 si limpias el mismo día. El ALB (USD 0.0225 por hora más LCU) y la EC2 cobran mientras existen. VPC origins no tiene costo adicional. No hay NAT Gateway ni VPC endpoints de interfaz.

## Limitaciones

| Limitación | Mejora para producción |
|---|---|
| Una sola instancia | Auto Scaling group en al menos dos AZ |
| HTTP entre CloudFront y el ALB | Certificado de ACM en el ALB y HTTPS only en el VPC origin |
| Sin WAF | AWS WAF en CloudFront |
| Sin logs de la app fuera de la instancia | Agente de CloudWatch |
| Una sola cuenta | VPC origins entre cuentas con AWS RAM |
| Configuración manual | CDK o Terraform |

## Limpieza

| # | Recurso | Nota |
|---|---|---|
| 1 | Distribución `lab-vpco` | **Disable**, esperar y luego **Delete** |
| 2 | VPC origin `lab-vpco-origin` | Después de borrar la distribución |
| 3 | ALB `lab-vpco-alb` | Detiene el cobro por hora |
| 4 | Target group `lab-vpco-tg` | |
| 5 | Instancia `lab-vpco-web` | **Terminate instance** |
| 6 | `lab-vpco-web-sg` y luego `lab-vpco-alb-sg` | No editar `CloudFront-VPCOrigins-Service-SG` |
| 7 | Internet Gateway `lab-vpco-igw` | **Detach** y luego **Delete** |
| 8 | Subnets | |
| 9 | VPC `lab-vpco-vpc` | |
| 10 | Budget (opcional) | |

## Autor

Francisco Escobar, AWS Community Builder (Networking and Content Delivery).

Íconos del diagrama: AWS Architecture Icons (paquete npm `aws-icons`).

## Licencia

[MIT](LICENSE)
