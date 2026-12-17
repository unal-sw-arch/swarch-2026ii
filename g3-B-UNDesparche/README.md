# UNDesparche: Prototipo 2

**Presentado por:**

-   Deibyd Santiago Barragan Gaitan - dbarragang@unal.edu.co
-   Jacobo Alzate Corredor - jalzateco@unal.edu.co
-   Víctor Camilo Cañón Castellanos - vcanonc@unal.edu.co
-   David Santiago Velasquez Gomez - dvelasquezg@unal.edu.co

**Docente:**

Santiago Suarez Suarez - ssuarez@unal.edu.co

Universidad Nacional de Colombia\
Facultad de Ingeniería\
Departamento de Ingeniería de Sistemas e Industrial\
2026

## Índice

-   [Lab 5: Throttling y evaluación de rendimiento](docs/performance/README.md)

-   [Contexto](#contexto)
-   [Alcance del proyecto](#alcance-del-proyecto)
-   [Funcionalidades principales del
    sistema](#funcionalidades-principales-del-sistema)
    -   [Características principales para el administrador del
        sistema](#características-principales-para-el-administrador-del-sistema)
    -   [Características principales para el administrador de
        eventos](#características-principales-para-el-administrador-de-eventos)
    -   [Características principales para el administrador de
        implementos](#características-principales-para-el-administrador-de-implementos)
    -   [Características principales para el
        miembro](#características-principales-para-el-miembro)
-   [Caracterización de actores](#caracterización-de-actores)
-   [Caracterización de entidades](#caracterización-de-entidades)
-   [Reglas de negocio](#reglas-de-negocio)
-   [Requerimientos funcionales](#requerimientos-funcionales)
-   [Requerimientos no funcionales](#requerimientos-no-funcionales)
    -   [Seguridad](#seguridad)
    -   [Rendimiento](#rendimiento)
    -   [Escalabilidad](#escalabilidad)
    -   [Disponibilidad](#disponibilidad)
    -   [Mantenibilidad](#mantenibilidad)
    -   [Portabilidad](#portabilidad)
    -   [Usabilidad](#usabilidad)
    -   [Interoperabilidad](#interoperabilidad)
    -   [Calidad](#calidad)
    -   [Concurrencia](#concurrencia)
    -   [Tácticas y patrones aplicados por atributo de calidad](#tácticas-y-patrones-aplicados-por-atributo-de-calidad)
-   [Arquitectura del sistema](#arquitectura-del-sistema)
    -   [Estructura de Componentes y Conectores (C&C)](#estructura-de-componentes-y-conectores-c-c)
    -   [Diagrama C&C](#diagrama-c-c)
    -   [Descripción de componentes](#descripción-de-componentes)
    -   [Interfaces y mecanismos de comunicación](#interfaces-y-mecanismos-de-comunicación)
    -   [Escenarios de interacción](#escenarios-de-interacción)
    -   [Estilos y patrones](#estilos-y-patrones)
    -   [Vista de Despliegue](#vista-de-despliegue)
        -   [Diagrama de Despliegue](#diagrama-de-despliegue)
        -   [Descripción de elementos y relaciones](#descripción-de-elementos-y-relaciones)
        -   [Descripción de patrones arquitecturales](#descripción-de-patrones-arquitecturales)
        -   [Infraestructura y comunicaciones](#infraestructura-y-comunicaciones)
    -   [Estructura por capas (Layered Structure)](#estructura-por-capas-layered-structure)
        -   [Diagrama de capas](#diagrama-de-capas)
        -   [Descripción de las capas](#descripción-de-las-capas)
        -   [Organización de módulos por capa](#organización-de-módulos-por-capa)
        -   [Reglas de dependencia](#reglas-de-dependencia)
    -   [Estructura de descomposición (Decomposition Structure)](#estructura-de-descomposición-decomposition-structure)
        -   [Diagrama de descomposición](#diagrama-de-descomposición)
        -   [Descripción de subsistemas y módulos](#descripción-de-subsistemas-y-módulos)
        -   [Responsabilidades de los módulos](#responsabilidades-de-los-módulos)
        -   [Dependencias entre módulos](#dependencias-entre-módulos)
    -   [Tácticas y patrones aplicados por atributo de calidad](#tácticas-y-patrones-aplicados-por-atributo-de-calidad)
-   [Guía de Despliegue y Ejecución](#guía-de-despliegue-y-ejecución)
    -   [Requisitos previos](#requisitos-previos)
    -   [Configuración de variables de entorno](#configuración-de-variables-de-entorno)
    -   [Ejecución de la infraestructura con Docker Compose](#ejecución-de-la-infraestructura-con-docker-compose)
    -   [Poblado y sembrado de la base de datos](#poblado-y-sembrado-de-la-base-de-datos)
    -   [Cuentas preconfiguradas para pruebas](#cuentas-preconfiguradas-para-pruebas)
    -   [Registrarse y probar roles](#registrarse-y-probar-roles)
    -   [Endpoints y puertos de acceso](#endpoints-y-puertos-de-acceso)
    -   [Ejecución de la aplicación móvil (Flutter)](#ejecución-de-la-aplicación-móvil-flutter)
    -   [Comandos útiles](#comandos-útiles)

### Descripción del proyecto

Este documento tiene como objetivo la recopilación, análisis y
especificación de los requerimientos de un sistema para la gestión de
eventos e implementos recreativos de la UNAL como proyecto de la materia
de Arquitectura de Software.

## Contexto

En la Universidad Nacional de Colombia, los estudiantes no cuentan con
un medio centralizado que les permita conocer las actividades y los
implementos recreativos disponibles dentro del campus. Como
consecuencia, muchos desconocen estos recursos y pierden oportunidades
de participación en espacios deportivos, culturales y recreativos.

Actualmente, la consulta de disponibilidad de implementos requiere
desplazarse físicamente a las distintas facultades, ya que no existe un
sistema que permita verificar esta información de manera remota. De
forma similar, la difusión de eventos se realiza principalmente a través
del correo institucional, lo que limita su alcance debido a la
saturación de mensajes que reciben los estudiantes.

A partir de esta situación, surge la necesidad de una solución que
centralice la información relacionada con implementos recreativos y
eventos, permitiendo su consulta, seguimiento y gestión de manera
eficiente. La propuesta plantea un sistema que facilite la visualización
de disponibilidad de implementos por facultad, así como la publicación y
consulta de eventos, integrando además mecanismos de notificación y
visualización geográfica dentro del campus.

UNDesparche está enfocado en el sector de la educación superior y la
gestión de bienestar institucional universitario. Su naturaleza consiste
en el desarrollo de una solución de software plataforma web orientada a
centralizar, promover y optimizar el acceso a actividades recreativas,
culturales y deportivas dentro de la Universidad Nacional de Colombia
(Sede Bogotá).

El sistema actúa como un puente directo entre las dependencias
administrativas de la universidad (facultades, áreas de deporte, cultura
y bienestar) y los estudiantes, resolviendo problemas de ineficiencia
logística en el préstamo presencial de implementos recreativos y fallas
en los canales masivos de comunicación institucional (correos no leídos,
carteleras físicas desactualizadas).

## Alcance del proyecto

Diseñar y desarrollar una aplicación web para la gestión de eventos y de
implementos recreativos en la Universidad Nacional de Colombia, que
permita la administración de inventarios y la visualización de
disponibilidad de implementos, como también la gestión y consulta de
eventos.

El sistema incluirá funcionalidades de registro, actualización,
consulta, seguimiento y reserva de implementos y eventos, con control de
acceso basado en roles (administrador general, administrador de eventos,
administrador de implementos y estudiantes), limitado al uso dentro de
la comunidad universitaria mediante autenticación institucional para el
préstamo de implementos, mientras que usuarios externos podrán
suscribirse a notificaciones de eventos sin autenticarse.

## Funcionalidades principales del sistema

A continuación, se enlistan las características y funcionalidades
proyectadas para el software, segmentadas por los roles que tendrá el
sistema:

### Características principales para el administrador del sistema

1.  **Gestión de usuarios:** El sistema permitirá crear, consultar y
    eliminar los datos de los usuarios registrados, asignarles un rol
    (Administrador del sistema, Administrador de eventos, Administrador
    de implementos, Miembros de la comunidad) y darle los permisos
    referentes a su rol.
2.  **Gestión de eventos:** Permite supervisar y gestionar todos los
    eventos registrados en el sistema, incluyendo su creación,
    modificación y eliminación en caso necesario.
3.  **Gestión de implementos:** Permite supervisar y administrar el
    inventario general de implementos recreativos registrados por las
    distintas facultades.
4.  **Gestión de cuentas:** El administrador del sistema puede bloquear
    cuentas por actividades indebidas.

### Características principales para el administrador de eventos

1.  **Gestión de eventos:** El administrador de eventos podrá crear,
    consultar, modificar y eliminar eventos (que haya creado antes de
    ser publicados), definiendo atributos como nombre, estado (por
    hacerse, en ejecución, cancelado, realizado), descripción, lugar,
    fecha y hora, categoría, entre otros.
2.  **Publicación de eventos:** El administrador de eventos podrá
    publicar los eventos para que sean visibles a los demás usuarios del
    sistema.

### Características principales para el administrador de implementos

1.  **Gestión de implementos:** El administrador de implementos podrá
    registrar, actualizar, eliminar y consultar implementos recreativos
    asociados a su respectiva facultad.
2.  **Gestión de disponibilidad:** El administrador de implementos podrá
    actualizar el estado de disponibilidad de los implementos.
3.  **Gestión de reservas:** El administrador de implementos podrá
    validar y gestionar las solicitudes de reserva realizadas por los
    estudiantes.

### Características principales para el miembro

Nota: llamaremos "miembro" al usuario registrado en la plataforma con
correo UNAL (@unal.edu.co).

1.  **Consulta de implementos:** El miembro podrá consultar el catálogo
    de implementos por facultades y verificar su disponibilidad.
2.  **Suscripción y notificaciones:** El miembro podrá realizar
    suscripciones a eventos o implementos y recibir notificaciones sobre
    cambios relevantes.
3.  **Reserva de implementos:** El miembro podrá realizar reservas
    temporales de implementos disponibles por un tiempo determinado.

## Caracterización de actores

| Actor | Descripción | Rango de Edad | Género | Gustos / Intereses | Discapacidad |
|---|---|---|---|---|---|
| Miembro de la Comunidad | Estudiantes, docentes o administrativos con correo @unal.edu.co que usan el sistema para consultar y reservar eventos e implementos | 15 – 100 años | Todos los géneros | Deportes, videojuegos, música, integración social, cultura y bienestar. | Puede presentar discapacidades motrices o visuales (el sistema NO implementará accesibilidad). |
| Administrador de Eventos | Estudiante, docente o funcionario administrativo encargado de proponer, publicar y gestionar la logística de eventos culturales o deportivos. | 18 – 65 años | Todos los géneros | Liderazgo estudiantil, difusión cultural, coordinación logística y animación de espacios públicos. | Puede presentar discapacidades motrices o visuales (el sistema NO implementará accesibilidad). |
| Administrador de Implementos | Funcionario de Bienestar Universitario o estudiante auxiliar del inventario y control físico de los implementos deportivos en las facultades. | 18 – 65 años | Todos los géneros | Control de inventarios, servicio al cliente, deportes y gestión administrativa. | Puede presentar discapacidades motrices o visuales (el sistema NO implementará accesibilidad). |
| Administrador del Sistema | Ingeniero de soporte encargado de supervisar los logs de auditoría, gestionar permisos globales de acceso y garantizar la operación técnica. | 22 – 60 años | Todos los géneros | Ciberseguridad, administración de bases de datos y optimización de software. | Puede presentar discapacidades motrices o visuales (el sistema NO implementará accesibilidad). |

## Caracterización de entidades

A continuación, se estructuran las características técnicas de los
elementos principales del dominio de software.

### 1. Miembros de la Comunidad (Usuarios)

-   **Descripción:** Entidad que tiene los datos de todas las personas
    registradas con credenciales institucionales (correo @unal.edu.co =
    Miembro de la Comunidad , Administrador de Eventos, Administrador de
    Implementos, Administrador del Sistema).
-   **Propiedades:** id_usuario, nombre completo, correo institucional
    (@unal.edu.co), facultad, rol (Valores permitidos: Miembro de la
    Comunidad , Administrador de Eventos, Administrador de Implementos,
    Administrador del Sistema), estado del usuario (Valores permitidos:
    Activo, Sancionado)., fecha_registro.

### 2. Evento

-   **Descripción:** Actividad con un objetivo concreto programada
    dentro de los límites geográficos del campus universitario. Pueden
    asistir tanto Miembros de la Comunidad universitaria como externos
    (personas sin correo @unal.edu.co), creada por un Administrador de
    Eventos.
-   **Propiedades:** id_evento, nombre del evento, descripción,
    publicado, lugar, fecha y hora de inicio, fecha y hora de fin,
    organizador, estado del evento (Valores permitidos: Programado, En
    Curso, Finalizado, Cancelado), categoría temática (Valores
    permitidos: Académico, Cultural, Deportivo, Asamblea, Parche, Otro),
    imagen.

### 3. Implemento

-   **Descripción:** Objeto, material recreativo o artículo deportivo de
    propiedad de la universidad, disponible en las facultades para
    préstamo a los Miembros de la Comunidad.
-   **Propiedades:** id_implemento, nombre del artículo, categoría
    (Valores permitidos: Balones, Raquetas, Mesas, Juegos recreativos,
    Juegos de mesa, otros), facultad propietaria, estado del implemento
    (valores permitidos: Disponible, No Disponible, Reservado,
    Prestado), descripción, imagen.

## Reglas de negocio

**RN-01 (Autenticación Exclusiva):** El sistema restringirá el registro
e inicio de sesión exclusivamente a usuarios que utilicen una cuenta con
dominio institucional (@unal.edu.co). Cualquier solicitud proveniente de
un dominio distinto será rechazada de manera automática.

**RN-02 (Vigencia Temporal de Reservas):** Al solicitar la reserva de un
implemento en estado "Disponible", su estado cambiará a "Reservado" y el
Miembro de la Comunidad dispondrá de un plazo improrrogable de diez (10)
minutos para realizar su retiro presencial en la facultad
correspondiente. Transcurrido dicho lapso sin la confirmación del
préstamo, el sistema cancelará la reserva y reajustará el estado del
implemento a "Disponible".

**RN-03 (Sanción por Daño o Deterioro de Implementos):** Si un
implemento es devuelto con daños o averías, el Administrador de
Implementos registrará la novedad, modificando el estado del Miembro de
la Comunidad de "Activo" a "Sancionado" y el del implemento a "No
Disponible". Esta sanción inhabilitará al usuario para realizar nuevas
reservas hasta que se efectúe el pago correspondiente o la reparación de
los daños causados.

**RN-04 (Exclusividad de Gestión por Facultad):** Un usuario únicamente
podrá gestionar o modificar la información de un implemento si cuenta
con el rol de Administrador de Implementos y el artículo pertenece
formalmente a la misma facultad registrada en su perfil.

**RN-05 (Límite de Reservas Simultáneas):** Un Miembro de la Comunidad
podrá tener registrado un máximo de un (1) implemento simultáneamente
bajo los estados "Reservado" o "Prestado" en todo el sistema.

## Requerimientos funcionales

Todo lo referente al que debe hacer la aplicación para cumplir sus
funcionalidades principales de manera óptima, satisfaciendo las
necesidades del cliente.

**RF-1.** El sistema debe permitir el registro e inicio de sesión de
usuarios mediante autenticación exclusiva con cuentas de correo
institucionales (@unal.edu.co) a través de Google.

**RF-2.** El sistema debe manejar los siguientes roles de usuario:
Administrador del sistema, Administrador de eventos, Administrador de
implementos y Miembro de la comunidad.

**RF-3.** El sistema debe permitir a todos los usuarios visualizar los
eventos públicos en un mapa interactivo del campus universitario.

**RF-4.** El sistema debe permitir filtrar todos los eventos por
categoría temática (Académico, Cultural, Deportivo, Asamblea, Parche,
Otro) y estado (Programado, En Curso, Finalizado, Cancelado).

**RF-5.** El sistema debe permitir ordenar el listado de eventos por
fecha y hora de inicio.

**RF-6.** El sistema debe permitir filtrar el catálogo de implementos
por categoría (Balones, Raquetas, Mesas, Juegos recreativos, Juegos de
mesa, otros).

**RF-7.** El sistema debe permitir a usuarios no registrados suscribirse
a las notificaciones de un evento específico ingresando una dirección de
correo electrónico válida.

**RF-8.** El sistema debe enviar notificaciones automáticas por correo
electrónico a los usuarios suscritos a un evento cuando ocurran cambios
relevantes en el mismo (modificación de lugar, fecha, hora o
cancelación).

**RF-9.** El sistema debe permitir a los miembros de la comunidad
consultar el catálogo completo e inventario de implementos recreativos
filtrados por facultad propietaria y verificar su estado de
disponibilidad (Disponible, No Disponible, Reservado, Prestado).

**RF-10.** El sistema debe mostrar un aviso de descargo de
responsabilidad antes de solicitar la reserva de cualquier implemento.

**RF-11.** El sistema debe permitir la reserva de un implemento
únicamente si el usuario está con estado Activo y acepta expresamente el
aviso de descargo de responsabilidad.

**RF-12.** El sistema debe permitir a los miembros de la comunidad
autenticados realizar la reserva temporal de un implemento en estado
"Disponible", cambiando su estado a "Reservado" por un plazo
improrrogable de diez (10) minutos para su retiro físico.

**RF-13.** El sistema debe cancelar automáticamente la reserva y cambiar
el estado del implemento de vuelta a "Disponible" si el plazo de diez
(10) minutos expira sin que el préstamo haya sido confirmado por el
Administrador de Implementos.

**RF-14.** El sistema debe validar y restringir que un miembro de la
comunidad sólo tenga máximo un (1) implemento activo simultáneamente
bajo el estado "Reservado" o "Prestado".

**RF-15.** El sistema debe permitir a los miembros de la comunidad
autenticados suscribirse a eventos para recibir notificaciones.

**RF-16.** El sistema debe permitir a los administradores de eventos
registrar eventos en el sistema especificando nombre, descripción,
lugar, fecha/hora de inicio, fecha/hora de fin, categoría temática y
opcionalmente una imagen asociada.

**RF-17.** El sistema debe guardar los eventos creados inicialmente en
estado de borrador (no publicado), impidiendo su visualización pública
hasta que su creador decida publicarlo.

**RF-18.** El sistema debe permitir a los administradores de eventos
publicar los eventos de su autoría para hacerlos visibles a la
comunidad.

**RF-19.** El sistema debe permitir a los administradores de eventos
modificar la información de los eventos creados por ellos.

**RF-20.** El sistema debe permitir a los administradores de eventos
cancelar los eventos creados por ellos cambiando su estado a
"Cancelado".

**RF-21.** El sistema debe impedir la eliminación física de eventos que
ya hayan sido publicados para preservar el historial del sistema.

**RF-22.** El sistema debe permitir a los administradores de implementos
registrar, consultar, modificar y eliminar físicamente implementos
recreativos asociados de manera exclusiva a su facultad registrada.

**RF-23.** El sistema debe permitir al administrador de implementos
gestionar el estado de los implementos de su facultad (Disponible, No
Disponible, Reservado, Prestado).

**RF-24.** El sistema debe permitir a los administradores de implementos
validar y procesar las solicitudes de reserva de implementos
pertenecientes a su facultad.

**RF-25.** El sistema debe permitir al administrador de implementos
reportar la entrega de un implemento dañado, cambiando automáticamente
el estado del usuario de "Activo" a "Sancionado" y el del implemento a
"No Disponible", restringiendo futuras reservas del usuario sancionado.

**RF-26.** El sistema debe permitir al administrador del sistema
consultar la lista completa de usuarios registrados mostrando su
id_usuario, nombre completo, correo institucional, facultad, rol, estado
(Activo, Sancionado) y fecha de registro.

**RF-27.** El sistema debe permitir al administrador del sistema buscar
usuarios por nombre completo o correo institucional y filtrarlos por rol
y estado actual.

**RF-28.** El sistema debe permitir al administrador del sistema asignar
o revocar roles de usuario, exceptuando la modificación sobre otros
administradores del sistema.

**RF-29.** El sistema debe permitir al administrador del sistema
bloquear o sancionar cuentas de usuario ante faltas cometidas y eliminar
usuarios registrados (excepto a otros administradores del sistema).

**RF-30.** El sistema debe permitir al administrador del sistema
supervisar, consultar, modificar o eliminar cualquier evento o
implemento registrado en la plataforma independientemente de la facultad
u organizador.

## Requerimientos no funcionales

El cómo la aplicación debe cumplir sus funcionalidades principales de
manera que satisfaga las necesidades del cliente y a su vez no presente
errores.

### Seguridad

**RNF-1.** El sistema debe integrar la plataforma Firebase
Authentication para autenticar a los usuarios de manera segura mediante
sus cuentas institucionales de Google.

**RNF-2.** El sistema debe finalizar automáticamente la sesión activa
del usuario tras detectar diez (10) minutos continuos de inactividad.

### Rendimiento

**RNF-3.** El tiempo de respuesta para la consulta de disponibilidad de
inventario y la carga del mapa interactivo no debe superar los dos (2)
segundos bajo condiciones normales de red.

**RNF-4.** El backend debe implementar un mecanismo de almacenamiento en
caché para las peticiones de alta frecuencia, optimizando la velocidad
de respuesta y reduciendo la carga sobre la base de datos.

### Escalabilidad

**RNF-5.** El sistema debe ser desplegado en contenedores Docker
independientes para la interfaz de usuario (frontend) y sus respectivos
microservicios o servicios de soporte.

**RNF-6.** La arquitectura del sistema debe permitir la incorporación
modular de nuevas funcionalidades o servicios sin degradar ni alterar la
operación de los módulos existentes.

### Disponibilidad

**RNF-7.** Ante la ocurrencia de fallas controladas, el sistema debe
registrar el evento de excepción y garantizar la continuidad operativa
sin comprometer ni perder la información del usuario.

**RNF-8.** El sistema debe contar con un proceso automatizado de
respaldo (backup) de la base de datos con una periodicidad semanal.

### Mantenibilidad

**RNF-9.** El código fuente debe apegarse al estándar de estilo PEP 8 e
implementar principios de Código Limpio (Clean Code) y patrones de
diseño reconocidos para favorecer su mantenibilidad.

**RNF-10.** El código fuente debe incluir documentación técnica clara
mediante comentarios e intencionados docstrings para clases, métodos y
módulos principales.

### Portabilidad

**RNF-11.** La aplicación web debe ser plenamente compatible y funcional
en las últimas dos versiones principales del navegador Google Chrome.

### Usabilidad

**RNF-12.** La interfaz gráfica de usuario debe contar con un diseño
adaptable (responsive) para su correcta visualización en diversos
dispositivos.

**RNF-13.** La navegación debe estructurarse de modo que el usuario
pueda acceder a cualquier funcionalidad principal en un máximo de cinco
(5) clics.

### Interoperabilidad

**RNF-14.** El sistema debe integrarse con Google Maps Platform para
visualizar de forma precisa la ubicación geográfica de los eventos en el
campus.

**RNF-15.** El sistema debe utilizar un servicio externo especializado
para el envío seguro y confiable de notificaciones por correo
electrónico.

### Calidad

**RNF-16.** El sistema debe incluir contar con pruebas unitarias que
cubra la lógica de los módulos principales.

**RNF-17.** El desarrollo debe emplear herramientas de análisis estático
de código (linters) para identificar y corregir posibles defectos
durante la fase de construcción.

### Concurrencia

**RNF-18.** El sistema debe prevenir condiciones de carrera para
garantizar la integridad de los datos, asegurando que un mismo
implemento no pueda ser reservado por más de un usuario simultáneamente.

**RNF-19.** La aplicación debe soportar de manera concurrente cerca de
400 usuarios a cualquier hora del día, funcionando de lunes a domingo
las 24 horas del día durante el periodo académico establecido por el
Consejo Universitario.

# Arquitectura del sistema

## Estructura de Componentes y Conectores (C&C)

### Diagrama C&C

El diagrama muestra dos clientes, un gateway, un balanceador de carga para `Events`, tres servicios de dominio, una base de datos relacional, un almacén clave-valor, un sistema de mensajería y los servicios externos de autenticación, mapas, almacenamiento y correo.

![C&C diagram](images/diagrama_c&c.png)


### Descripción de componentes

| Componente | Responsabilidad |
|---|---|
| **ReactWebPage** | Interfaz web desarrollada en React. Se comunica con el Gateway, Firebase Authentication y Google Maps. |
| **FlutterMobileApp** | Aplicación móvil desarrollada en Flutter. Utiliza las mismas integraciones que el cliente web. |
| **APIGateway** | API desarrollada con FastAPI. Valida los ID Tokens de Firebase y encamina las solicitudes a los servicios de dominio por un canal cifrado con autenticación mutua (mTLS), presentando su certificado de cliente. Añade a las solicitudes internas el contexto del usuario mediante encabezados. No contiene lógica de negocio ni sustituye la autorización de cada servicio. Mantiene en memoria una caché de datos de usuario con TTL de 60 segundos y limita a 15 por segundo las solicitudes de suscripción a eventos; la validación del token se realiza en cada solicitud protegida. |
| **LoadBalancer** | Balanceador de carga interno implementado con HAProxy 3.2. Se interpone entre el Gateway y las instancias de `Events`: recibe por `inlBalPt` las solicitudes de `Events` que envía el Gateway y las distribuye por `outlBalPt` entre las réplicas HTTP mediante Round Robin, sin afinidad de sesión. Comprueba la salud de cada instancia con `GET /health/ready/` y retira o reincorpora réplicas según el resultado, sin reiniciarse. Acepta solo conexiones del Gateway autenticadas por certificado de cliente y presenta su propio certificado de cliente hacia `Events`, por un canal cifrado con autenticación mutua (mTLS). No contiene lógica de negocio: la autenticación, la caché y el throttling permanecen en el Gateway. |
| **Users** | Servicio desarrollado con Django REST Framework, servido con uvicorn sobre TLS/mTLS. Gestiona usuarios, roles y estados. Acepta solo conexiones del Gateway autenticadas por certificado de cliente y comprueba la identidad recibida consultando su propia base de datos. |
| **Events** | Servicio desarrollado con Django REST Framework, servido con uvicorn sobre TLS/mTLS. Gestiona eventos y suscripciones. Acepta solo conexiones del Gateway autenticadas por certificado de cliente. Persiste los datos en su base de datos de `PostgreSQL` y utiliza Firebase Storage para las imágenes. Aplica los permisos de las operaciones sobre eventos. Programa en `RedisCache` el inicio y el fin de los eventos publicados para actualizar su estado al llegar la hora. |
| **Inventory** | Servicio desarrollado con Django REST Framework, servido con uvicorn sobre TLS/mTLS. Gestiona implementos, disponibilidad, reservas y préstamos. Acepta solo conexiones del Gateway autenticadas por certificado de cliente. Persiste los datos en su base de datos de `PostgreSQL` y utiliza Firebase Storage para las imágenes. Aplica las reglas de autorización del inventario. Programa en `RedisCache` el vencimiento de cada reserva para liberarla cuando se cumple el plazo de diez minutos. |
| **PostgreSQL** | Servidor de bases de datos relacional. Aloja una base de datos independiente para cada servicio de dominio: `undesparche_users`, `undesparche_events` y `undesparche_inventory`. Los servicios acceden a ellas mediante Django ORM. |
| **RedisCache** | Almacén clave-valor implementado con Redis. Guarda claves con tiempo de vida que representan los cambios de estado pendientes de `Events` e `Inventory`, cada servicio en su propia base de datos lógica. Cuando una clave expira, notifica al servicio que la creó. |
| **NotificationsQueue** | Cola de mensajes implementada con RabbitMQ. Recibe mensajes publicados por `Events` e `Inventory` y los entrega al consumidor. |
| **Notifications** | Servicio independiente desarrollado con FastAPI. Consume mensajes de RabbitMQ, construye los correos y solicita su envío a Brevo. |
| **FirebaseAuth** | Proveedor externo de autenticación. Los clientes obtienen ID Tokens que el Gateway valida en las solicitudes protegidas. |
| **GoogleMapsAPI** | Servicio externo de mapas, utilizado directamente por los clientes para mostrar ubicaciones. |
| **Firebase Storage** | Almacenamiento externo utilizado por `Events` e `Inventory` para las imágenes de eventos e implementos. |
| **Brevo** | Servicio externo utilizado por `Notifications` para el envío de correos electrónicos. |

### Interfaces y mecanismos de comunicación

Cada conexión del diagrama enlaza los puertos indicados en la tabla. Los mecanismos corresponden al protocolo o tecnología utilizada en esa comunicación.

| Origen | Puerto de salida | Destino | Puerto de entrada | Mecanismo |
|---|---|---|---|---|
| `ReactWebPage` | `fbAuthPt` | `FirebaseAuth` | `authPt` | SDK de Firebase sobre HTTPS |
| `FlutterMobileApp` | `fbAuthPt` | `FirebaseAuth` | `authPt` | SDK de Firebase sobre HTTPS |
| `ReactWebPage` | `apiPt` | `APIGateway` | `webApiPt` | HTTP |
| `FlutterMobileApp` | `apiPt` | `APIGateway` | `mobileApiPt` | HTTP |
| `ReactWebPage` | `mapsPt` | `GoogleMapsAPI` | `apiPt` | API de Google Maps sobre HTTPS |
| `FlutterMobileApp` | `mapsPt` | `GoogleMapsAPI` | `apiPt` | API de Google Maps sobre HTTPS |
| `APIGateway` | `usersPt` | `Users` | `apiPt` | HTTPS con mTLS |
| `APIGateway` | `eventsPt` | `LoadBalancer` | `inlBalPt` | HTTPS con mTLS |
| `LoadBalancer` | `outlBalPt` | `Events` | `apiPt` | HTTPS con mTLS, Round Robin entre réplicas |
| `APIGateway` | `invPt` | `Inventory` | `apiPt` | HTTPS con mTLS |
| `Users` | `dbPt` | `PostgreSQL` | `queryPt` | Django ORM / conexión PostgreSQL |
| `Events` | `dbPt` | `PostgreSQL` | `queryPt` | Django ORM / conexión PostgreSQL |
| `Inventory` | `dbPt` | `PostgreSQL` | `queryPt` | Django ORM / conexión PostgreSQL |
| `Events` | `reCaPt` | `RedisCache` | `queryPt` | RESP, escritura de claves y suscripción a expiraciones |
| `Inventory` | `reCaPt` | `RedisCache` | `queryPt` | RESP, escritura de claves y suscripción a expiraciones |
| `Events` | `fbStgPt` | `Firebase Storage` | `objStgPt` | API de Firebase Storage |
| `Inventory` | `fbStgPt` | `Firebase Storage` | `objStgPt` | API de Firebase Storage |
| `Events` | `ntfsPt` | `NotificationsQueue` | `prodPt` | AMQP, publicación de mensajes |
| `Inventory` | `ntfsPt` | `NotificationsQueue` | `prodPt` | AMQP, publicación de mensajes |
| `NotificationsQueue` | `conPt` | `Notifications` | `queuePt` | AMQP, consumo de mensajes |
| `Notifications` | `brevoPt` | `Brevo` | `emailApiPt` | API HTTP de Brevo |

En las solicitudes protegidas, los clientes envían el ID Token en `Authorization: Bearer <token>`. El Gateway lo valida y transmite la identidad del usuario a los servicios mediante los encabezados `X-From-Gateway`, `X-User-Id`, `X-User-Email`, `X-User-Role`, `X-User-Faculty` y `X-User-Status`. El token de Firebase no se reenvía. Las solicitudes públicas pueden llegar sin contexto de usuario.

El Gateway reenvía cada solicitud por un canal cifrado con autenticación mutua (TLS/mTLS), y cada servicio aplica sus propios permisos. `Users` reconstruye el usuario consultando su base de datos; `Events` e `Inventory` utilizan el contexto recibido para evaluar sus reglas de acceso.

Las solicitudes dirigidas a `Events` no llegan directamente al servicio: el Gateway las envía al `LoadBalancer` (`eventsPt` → `inlBalPt`), que las reparte por `outlBalPt` entre las instancias HTTP de `Events` mediante Round Robin, sin afinidad de sesión. El `LoadBalancer` es el único camino del Gateway hacia `Events`; comprueba la salud de cada réplica y retira o reincorpora instancias según el resultado, sin reiniciarse. El Gateway conserva la autenticación, la caché de usuario y el throttling de suscripciones, que se aplican antes de invocar al balanceador. El detalle de la configuración, las pruebas y los resultados de rendimiento está en [Load Balancer — HAProxy para Events](docs/performance/load-balancer.md).

Para `POST /events/{id}/subscribe/`, el Gateway controla la admisión antes de reenviar: acepta hasta 15 solicitudes en cualquier segundo móvil para todos los eventos y devuelve `429` con `Retry-After` al exceso. Las solicitudes rechazadas no llegan a `PostgreSQL` ni a `NotificationsQueue`. El flujo y las vistas arquitectónicas actualizadas se detallan en [Throttling de suscripciones](docs/performance/subscription-throttling.md).

Los cambios de estado que dependen del tiempo se programan en `RedisCache`. `Events` escribe las claves de inicio y fin desde cualquiera de sus réplicas, siempre en la base lógica 0. Un único `events-worker` escucha expiraciones y actualiza EventsDB. Cada 30 segundos reconcilia el estado y vuelve a programar claves pendientes, cubriendo expiraciones perdidas o interrupciones de Redis. La escritura de ambas claves es atómica en Redis y las modificaciones se serializan por fila de PostgreSQL entre las réplicas. `Inventory` mantiene su base lógica 1 y su listener propio. `Notifications` consume los mensajes de forma continua y solicita el envío del correo a Brevo.

**Consideración de seguridad:** la comunicación interna viaja cifrada sobre TLS con autenticación mutua (mTLS). Cada servicio exige el certificado de cliente del Gateway, firmado por una CA interna, y rechaza cualquier conexión en texto plano o sin ese certificado. Así los encabezados `X-From-Gateway` y `X-User-*` quedan protegidos frente a interceptación y falsificación por un par en la misma red. El detalle está en [Secure Channel (TLS/mTLS)](docs/security/secure-channel/README.md).

El camino hacia `Events` atraviesa el `LoadBalancer`, por lo que no es un único túnel sino **dos tramos mTLS encadenados**: Gateway→`LoadBalancer` y `LoadBalancer`→`Events`. HAProxy no reenvía el tráfico cifrado (*passthrough*): termina el TLS del Gateway y reabre una conexión TLS nueva hacia la instancia de `Events` elegida, porque necesita el tráfico en claro dentro del proceso para balancear por HTTP y ejecutar las comprobaciones de salud. El tráfico nunca viaja sin cifrar por la red; solo se descifra en memoria dentro del contenedor de HAProxy. Como el `LoadBalancer` presenta su propio certificado de cliente (`events-lb-client`), el par que `Events` autentica es el balanceador, no el Gateway, y el Gateway autentica al balanceador en lugar de a `Events`.

### Escenarios de interacción

#### 1. Autenticación y solicitud protegida

1. El cliente se autentica directamente con `FirebaseAuth` y obtiene un ID Token.
2. Envía la solicitud al Gateway con el token en el encabezado `Authorization`.
3. El Gateway valida el token y obtiene el identificador del usuario (`firebase_uid`).
4. Si no tiene datos vigentes en caché, consulta a `Users`; si el usuario no existe, solicita su creación.
5. El Gateway añade los encabezados de contexto y reenvía la solicitud al servicio correspondiente.
6. El servicio verifica los permisos, ejecuta la operación y devuelve la respuesta a través del Gateway.

#### 2. Consulta y visualización de eventos

1. El cliente solicita los eventos al Gateway.
2. El Gateway reenvía la solicitud a `Events`.
3. `Events` consulta su base de datos en `PostgreSQL` y devuelve los eventos correspondientes.
4. El cliente utiliza los datos de ubicación para mostrarlos mediante `GoogleMapsAPI`, sin pasar por el Gateway.

#### 3. Cambio de evento y envío de correo

1. El cliente envía al Gateway una solicitud para crear o modificar un evento.
2. El Gateway valida la identidad y remite la solicitud a `Events`.
3. `Events` verifica los permisos y guarda los cambios en `PostgreSQL`.
4. Si el evento está publicado, `Events` reprograma en `RedisCache` las claves de inicio y fin según las fechas vigentes; si el evento se cancela, las elimina.
5. Si el cambio requiere notificaciones, `Events` publica un mensaje en `NotificationsQueue` mediante AMQP.
6. `Notifications` consume el mensaje y solicita a Brevo el envío del correo mediante su API.

#### 4. Reserva y vencimiento de un implemento

1. El cliente solicita a `Inventory` la disponibilidad de un implemento.
2. `Inventory` consulta su base de datos en `PostgreSQL` y, al recibir una solicitud de reserva, verifica las reglas correspondientes, incluido el límite de un implemento reservado o prestado por miembro.
3. Si se cumplen las condiciones, registra la reserva, que debe confirmarse en un plazo de diez minutos, y escribe en `RedisCache` una clave que expira al terminar ese plazo.
4. Si la reserva se confirma o se cancela antes del vencimiento, `Inventory` elimina la clave.
5. Si la clave expira, `RedisCache` lo notifica a `Inventory`, que cancela la reserva y restablece la disponibilidad del implemento.
6. Si corresponde enviar una notificación, `Inventory` publica el mensaje en RabbitMQ para que `Notifications` lo procese y solicite el envío a Brevo.

#### 5. Inicio y fin de un evento

1. Al publicarse un evento, `Events` escribe en `RedisCache` una clave que expira en la fecha de inicio y otra que expira en la fecha de fin.
2. Cuando expira la clave de inicio, `RedisCache` lo notifica a `Events`, que cambia el estado del evento a En Curso.
3. Cuando expira la clave de fin, `Events` cambia el estado del evento a Finalizado.
4. En cada cambio, `Events` publica un mensaje en `NotificationsQueue` para avisar a los suscriptores del evento.

### Estilos y patrones

La vista C&C combina seis estilos y patrones. La tabla resume dónde se aplica cada uno; las subsecciones explican cómo se aplican y qué limitaciones tienen en esta implementación.

| Estilo o patrón | Componentes | Conectores |
|---|---|---|
| Cliente-servidor | Clientes, `APIGateway`, `LoadBalancer`, servicios de dominio, `PostgreSQL`, `RedisCache` y servicios externos | HTTP (clientes↔Gateway), HTTPS con mTLS (Gateway↔servicios y Gateway↔`LoadBalancer`↔`Events`), Django ORM, RESP, HTTPS |
| Microservicios | `Users`, `Events`, `Inventory`, `Notifications` | HTTPS con mTLS a través del Gateway, AMQP |
| API Gateway | `APIGateway` | HTTP desde los clientes y HTTPS con mTLS hacia los servicios |
| Balanceo de carga | `APIGateway`, `LoadBalancer`, instancias de `Events` | HTTPS con mTLS, Round Robin con comprobaciones de salud |
| Publicación/suscripción | `Events`, `Inventory`, `NotificationsQueue`, `Notifications`, `RedisCache` | AMQP, RESP |
| Base de datos por servicio | `Users`, `Events`, `Inventory`, `PostgreSQL`, `RedisCache` | Django ORM, RESP |

#### Cliente-servidor

Un componente cliente inicia una solicitud y un componente servidor la atiende y responde. Es el estilo de la mayoría de los conectores del diagrama, y en todos ellos la comunicación es síncrona:

- `ReactWebPage` y `FlutterMobileApp` son clientes del `APIGateway` por HTTP. Solo presentan la información; no contienen reglas de negocio.
- El `APIGateway` es, a su vez, cliente de `Users` e `Inventory`, y del `LoadBalancer` para alcanzar `Events`, sobre un canal HTTPS con autenticación mutua (mTLS). El `LoadBalancer` actúa como servidor frente al Gateway y como cliente frente a las instancias de `Events`.
- Los servicios de dominio son clientes de `PostgreSQL` mediante Django ORM, y `Events` e `Inventory` son clientes de `RedisCache` mediante RESP cuando escriben o borran claves.
- Los clientes usan `FirebaseAuth` y `GoogleMapsAPI`; `Events` e `Inventory` usan Firebase Storage, y `Notifications` usa Brevo. En estos casos el servidor es un servicio externo.

El servidor no guarda la sesión del cliente: cada solicitud protegida lleva su ID Token y el Gateway lo valida de nuevo.

#### Microservicios

El backend se divide en servicios pequeños, cada uno responsable de un dominio: `Users` (usuarios y roles), `Events` (eventos y suscripciones), `Inventory` (implementos, reservas y préstamos) y `Notifications` (envío de correos). Cada servicio tiene su propio código, su propia imagen y su propio contenedor, y se puede construir o reiniciar sin detener a los demás.

Los servicios no se llaman entre sí. Las solicitudes de los clientes llegan a cada uno a través del Gateway, y la identidad del usuario viaja en los encabezados `X-User-*`, por lo que `Events` e `Inventory` no consultan a `Users`. La única comunicación entre servicios es la publicación de mensajes de `Events` e `Inventory` hacia `Notifications` mediante RabbitMQ.

Cada servicio usa la tecnología que conviene a su función: Django REST Framework para los servicios de dominio y FastAPI para el Gateway y `Notifications`. Todos se ejecutan en el mismo equipo, así que la independencia es de código y de despliegue, no de infraestructura física.

#### API Gateway

El `APIGateway` es el único punto de entrada al backend. Los clientes no conocen la dirección de los servicios de dominio, y sus puertos no se publican fuera de Docker. El Gateway:

- valida el ID Token de Firebase y el dominio `@unal.edu.co` en cada solicitud protegida;
- obtiene o crea el usuario en `Users` y lo guarda en una caché en memoria con TTL de 60 segundos;
- encamina la solicitud según su prefijo (`/users/`, `/events/`, `/inventory/`) y añade los encabezados `X-From-Gateway` y `X-User-*`;
- limita a 15 por segundo las solicitudes de suscripción a eventos.

No contiene lógica de negocio ni decide permisos: cada servicio aplica su propia autorización con el contexto recibido. Como concentra todo el tráfico, si el Gateway falla los clientes pierden el acceso al backend.

#### Balanceo de carga

`Events` se despliega con varias instancias HTTP idénticas, y el `LoadBalancer` (HAProxy) reparte entre ellas las solicitudes que recibe del Gateway. El patrón aplica la táctica *Maintain Multiple Copies of Computations* del atributo de rendimiento y escalabilidad: varias copias del mismo servicio atienden la carga en paralelo.

- El reparto es Round Robin con peso igual y sin afinidad de sesión, porque las instancias no guardan estado entre solicitudes.
- El `LoadBalancer` comprueba la salud de cada réplica con `GET /health/ready/` y la retira tras fallos consecutivos o la reincorpora tras éxitos, sin reiniciarse.
- El Gateway no pertenece a la red interna de `Events`, por lo que el `LoadBalancer` es el único camino hacia el servicio. Si todas las réplicas están caídas, devuelve `503`; un tiempo de espera del servidor devuelve `504`. `Users` e `Inventory` siguen disponibles durante una caída total de `Events`.
- El balanceador no participa en la autenticación, la caché ni el throttling: esas responsabilidades permanecen en el Gateway, que rechaza el exceso antes de invocarlo.

El detalle de la configuración, las pruebas de reparto, failover y arranque degradado, y los resultados de rendimiento están en [Load Balancer — HAProxy para Events](docs/performance/load-balancer.md).

#### Publicación/suscripción

El componente que produce la información la publica sin conocer quién la recibe, y el componente que la necesita se suscribe a ella. El sistema aplica este patrón en dos lugares:

| Uso | Publicador | Intermediario | Suscriptor | Qué se publica |
|---|---|---|---|---|
| Notificaciones por correo | `Events`, `Inventory` | `NotificationsQueue` (RabbitMQ) | `Notifications` | El tipo de notificación, los destinatarios y los datos del correo. |
| Cambios de estado por tiempo | `RedisCache` | Canal de expiración de cada base de datos lógica | `Events`, `Inventory` | El nombre de la clave que expiró. |

En las notificaciones, `Events` e `Inventory` publican en el exchange `notifications` y RabbitMQ entrega el mensaje a la cola que consume `Notifications`. Los productores responden al cliente sin esperar el envío del correo y no conocen las plantillas ni a Brevo. Si el envío falla, `Notifications` reintenta o mueve el mensaje a la cola de mensajes muertos.

En los cambios de estado, el sentido se invierte: `Events` e `Inventory` escriben las claves en Redis como clientes y se suscriben al canal de expiración de su base de datos lógica. Cuando una clave expira, Redis publica el aviso y el servicio actualiza el estado. Redis no guarda estos avisos: si el servicio está detenido o sin conexión cuando la clave expira, el aviso se pierde y el cambio se aplica cuando el servicio vuelve a iniciar o se reconecta, y revisa los registros pendientes.

#### Base de datos por servicio

Cada servicio de dominio es dueño de sus datos y ningún otro servicio accede a ellos. `PostgreSQL` es un solo componente, pero aloja una base de datos separada por servicio, y `RedisCache` hace lo mismo con sus bases de datos lógicas:

| Servicio | Base de datos en `PostgreSQL` | Base de datos lógica en `RedisCache` |
|---|---|---|
| `Users` | `undesparche_users` | — |
| `Events` | `undesparche_events` | `0` |
| `Inventory` | `undesparche_inventory` | `1` |

Como las bases de datos son distintas, no hay llaves foráneas entre servicios. `Events` e `Inventory` guardan el `firebase_uid` y el correo del usuario como datos propios, en lugar de referenciar la tabla de `Users`. `Notifications` no tiene base de datos: la información que necesita viaja en el mensaje.

La separación es lógica, no física. Las tres bases comparten el mismo servidor, así que una falla de `PostgreSQL` detiene a los tres servicios. Además, los tres usan el mismo usuario de base de datos (`undesparche`), por lo que el aislamiento depende de la configuración de cada servicio y no de permisos del servidor.

---

## Vista de Despliegue

### Diagrama de Despliegue

![Vista de despliegue con segmentación de red del Laboratorio 4](images/diagrama_despliegue_seguridad.svg)


### Descripción de elementos y relaciones

La vista asigna cada componente de la vista C&C al elemento del entorno donde se ejecuta, mediante la relación `deployed_in`. El diagrama muestra el despliegue local segmentado y las conexiones controladas hacia los servicios SaaS.

En **Local (MyPC)** los servicios corren como contenedores Docker. Nueve redes separan el tráfico: `public` conecta frontend y Gateway; `backend` enlaza Gateway con Users, Inventory y el balanceador `events-lb`; `events_backend` conecta `events-lb` con las dos instancias de Events; `data` limita las conexiones a PostgreSQL; `messaging` conecta productores y consumidores con RabbitMQ; `cache` conecta Events, `events-worker` e Inventory con Redis; y tres redes puente dedicadas habilitan el egreso de Events, Inventory y Notifications a sus integraciones externas. Solo frontend (`5172`) y Gateway (`8000`) publican puertos en el host. La base de datos, Redis, los servicios internos y el broker no exponen puertos directamente al host. En **Client**, la app móvil corre como APK en un teléfono Android; en **Cloud** están Firebase Auth, Firebase Storage, Google Maps y Brevo.

La segmentación limita la conectividad entre zonas, y sobre ella el canal Gateway↔servicios cifra y autentica mutuamente las llamadas internas (mTLS). El Gateway es el punto de entrada desde `public`; los servicios solo se comunican por las redes que necesitan y solo aceptan al Gateway autenticado por certificado. El diagrama refleja la topología del laboratorio de seguridad y debe cotejarse con el Compose de esa entrega antes de desplegarla.

El teléfono llega al equipo por HTTP, usando la IP del PC en la red local y los puertos 5172 (frontend) y 8000 (gateway). Dentro del equipo, el Gateway alcanza a los servicios de dominio por nombre de servicio sobre HTTPS con mTLS. Las peticiones a Events pasan por `events-lb`, que las reparte entre `events` y `events-replica`. El resto de contenedores se comunica por nombre de servicio en las redes que crea Docker Compose. Las llamadas hacia Cloud salen del equipo por HTTPS.

Todos los nodos locales dependen de un mismo equipo, así que si este falla el sistema completo se detiene. Si falla db, se detienen users, events e inventory. Si falla rabbitmq, dejan de enviarse correos, pero el resto del sistema sigue funcionando. Si falla redis, events e inventory siguen atendiendo solicitudes, pero los cambios de estado por tiempo se detienen hasta que redis vuelve a estar disponible; en ese momento los servicios se reconectan y aplican los cambios pendientes.

### Descripción de patrones arquitecturales

El despliegue está **orientado a contenedores**. Cada componente tiene su propia imagen y su propio contenedor, y `docker-compose.yml` los levanta juntos en un solo host. Así cada servicio se puede construir, reiniciar o reemplazar sin tocar a los demás.

Los nodos se organizan por zonas según quién puede alcanzarlos. Frontend y Gateway están en la **DMZ**; el Gateway comunica esa zona con el backend. Los servicios de dominio, el balanceador `events-lb`, RabbitMQ y Redis están en **Internal**, mientras PostgreSQL queda en **Restrict**. Las redes `internal: true` (`backend`, `events_backend`, `data`, `messaging` y `cache`) impiden el egreso directo; las redes puente dedicadas habilitan solo las salidas requeridas por las integraciones externas. La figura distingue estos límites de conectividad y los puertos publicados en el host.

### Infraestructura y comunicaciones

El modelo de despliegue es **híbrido**. Los componentes propios corren en la infraestructura Local (MyPC): un equipo con Windows 11, Ryzen 7 5700 y 32 GB de RAM, sobre Docker Engine. Autenticación, almacenamiento de imágenes, mapas y correo se consumen como SaaS desde la nube pública. La infraestructura Client es el teléfono del usuario, conectado a la misma red que el equipo.

---
## Estructura por capas (Layered Structure)

### Diagrama de capas

![Diagrama de capas](images/diagrama_capas.png)


La vista organiza el sistema en **cuatro capas lógicas** y reparte los módulos de la descomposición por funcionalidad entre ellas. Un módulo funcional puede tener una parte de cliente en la capa 1 y una parte de servicio en la capa 3; por eso una misma funcionalidad aparece en más de una capa.

| Capa | Categoría de origen | Subsistemas | Componentes del C&C |
|---|---|---|---|
| **Presentation Layer** | Front-End & Gateway | Presentation Subsystem | `ReactWebPage`, `FlutterMobileApp` |
| **API & Gateway Layer** | Front-End & Gateway | API & Gateway Subsystem | `APIGateway` |
| **Core Business Logic Layer** | Core Business Logic | User Management, Inventory y Event Management | `Users`, `Inventory`, `Events` |
| **Support & Integration Layer** | Support & Integration Services | Asynchronous & Notification Subsystem | `NotificationsQueue` (interacción), `Notifications` |

### Descripción de las capas

#### Capa 1: Presentation Layer

Es la capa de mayor nivel de abstracción y la más cercana al usuario final. Contiene los clientes web (React) y móvil (Flutter), con los que los miembros de la comunidad consultan el catálogo de implementos, visualizan los eventos en el mapa del campus, consultan disponibilidad y realizan reservas.

Agrupa las partes de cliente de las funcionalidades: Mapa Interactivo del Campus, Ciclo de Vida y Suscripción de Eventos, Catálogo e Inventario de Equipos, Lógica y Temporizador de Reservas, Autenticación Firebase y Roles, y Gestión de Perfiles.

Sus responsabilidades son renderizar las interfaces, capturar la interacción del usuario, gestionar el estado de navegación y de la sesión, obtener el ID Token directamente desde `FirebaseAuth` y mostrar las ubicaciones de los eventos con `GoogleMapsAPI`.

No contiene reglas de negocio, no accede a las bases de datos y no se comunica con los servicios de dominio. Todas las operaciones sobre usuarios, eventos, implementos y reservas se delegan a la API & Gateway Layer.

#### Capa 2: API & Gateway Layer

Es el punto único de entrada al backend y la primera frontera de seguridad. Recibe las solicitudes HTTP de los clientes, valida el ID Token de Firebase en cada solicitud protegida y encamina cada petición al servicio de dominio correspondiente.

Su lógica verifica que el correo pertenezca al dominio `@unal.edu.co` y esté verificado, y crea el usuario en Users durante su primer inicio de sesión. Para construir el contexto interno, añade los encabezados `X-From-Gateway`, `X-User-Id`, `X-User-Email`, `X-User-Role`, `X-User-Faculty` y `X-User-Status`. El token de Firebase no se reenvía a los servicios de dominio.

Mantiene en memoria una caché de datos de usuario con TTL de 60 segundos. Si la información no está vigente, consulta a Users; si el usuario no existe, solicita su creación.

No contiene lógica de negocio ni reemplaza la autorización propia de cada servicio. Se limita al enrutamiento, la validación de identidad y la transmisión del contexto del usuario.

#### Capa 3: Core Business Logic Layer

Contiene las reglas del dominio universitario. Cada servicio de esta capa es autónomo y tiene su propia base de datos.

- **Perfiles y Usuarios (Users):** administra usuarios, roles y estados. Aplica sus permisos con el contexto recibido del Gateway: el administrador del sistema no puede modificar ni eliminar a otro administrador del sistema, el administrador de implementos solo puede cambiar el estado de un usuario, y el alta de usuarios nunca acepta rol ni estado.
- **Eventos y Suscripciones (Events):** gestiona eventos, publicación, suscripciones y bajas por token. Aplica los permisos sobre el propietario del evento, valida fechas, redondea las coordenadas a 6 decimales y no permite editar eventos cancelados o finalizados. Guarda las imágenes en Firebase Storage.
- **Catálogo de Equipos (Inventory):** gestiona implementos y su disponibilidad. Aplica los permisos del administrador de la misma facultad, impide asignar manualmente los estados Reservado y Prestado, y guarda las imágenes en Firebase Storage.
- **Reservas y Préstamos (Inventory):** aplica la regla de una sola reserva o préstamo activo por usuario, el plazo de confirmación de diez minutos y la liberación de reservas vencidas cuando expira su clave en Redis.

Cada servicio accede solo a su base de datos PostgreSQL mediante Django ORM: Users usa `undesparche_users`, Events usa `undesparche_events` e Inventory usa `undesparche_inventory`. Events e Inventory programan en Redis los cambios de estado que dependen del tiempo y publican mensajes cuando esos cambios requieren notificación.

Esta capa no conoce cómo se construyen las interfaces ni cómo se envían los correos.

#### Capa 4: Support & Integration Layer

Es la capa de menor nivel de abstracción y la más cercana a la infraestructura. Proporciona la comunicación asíncrona y el procesamiento en segundo plano que necesita la capa de negocio.

Events e Inventory no se comunican con el servicio de notificaciones: publican mensajes mediante el módulo Publicador AMQP, usando RabbitMQ. El módulo Consumidor AMQP recibe esos mensajes y el Motor de Notificaciones selecciona la plantilla, renderiza el correo y lo envía a través de Brevo.

Este desacoplamiento evita que la lógica de negocio dependa del mecanismo de envío y permite procesar las notificaciones sin bloquear la respuesta de los servicios de eventos e inventario.

PostgreSQL, Redis, RabbitMQ, Firebase Storage, `FirebaseAuth`, `GoogleMapsAPI` y Brevo no son módulos del sistema: son componentes de infraestructura o servicios externos utilizados desde los módulos ya definidos.

### Organización de módulos por capa

| Capa | Subsistema | Módulo | Responsabilidad | Componente C&C | Estructura interna |
|---|---|---|---|---|---|
| Presentation Layer | Front-End & Gateway | Presentation Subsystem | Web Client App (React) | Renderizar el catálogo de implementos, el mapa de eventos y la interfaz de reservas. Gestionar el estado de la sesión en el navegador. | `ReactWebPage` |
| Presentation Layer | Front-End & Gateway | Presentation Subsystem | Mobile Client App | Proporcionar la interfaz móvil e integrar el SDK de autenticación en dispositivos móviles. | `FlutterMobileApp` |
| API & Gateway Layer | Front-End & Gateway | API & Gateway Subsystem | API Routing & Auth Middleware | Recibir y encaminar el tráfico de los clientes, validar los tokens de Firebase, construir el contexto del usuario y mantener la caché de usuarios con TTL de 60 segundos. No contiene lógica de negocio. | `APIGateway` |
| Core Business Logic Layer | Core Business Logic | User Management Subsystem | User Profile & Status Engine | Validar usuarios con correo institucional, administrar perfiles, roles y estados, y persistir la información en `undesparche_users`. También comprueba la identidad recibida consultando su propia base de datos. | `Users` |
| Core Business Logic Layer | Core Business Logic | Inventory Subsystem | Equipment Inventory Engine | Registrar, actualizar, consultar y eliminar implementos; filtrarlos por categoría; controlar su disponibilidad y vincular sus imágenes en Firebase Storage. Persiste en `undesparche_inventory`. | `Inventory` |
| Core Business Logic Layer | Core Business Logic | Inventory Subsystem | Reservation Logic | Procesar reservas y préstamos, aplicar el límite de un implemento por miembro, programar en Redis el plazo de confirmación de diez minutos y cancelar las reservas vencidas restableciendo la disponibilidad. | `Inventory` |
| Core Business Logic Layer | Core Business Logic | Event Management Subsystem | Event Lifecycle Engine | Crear, modificar y cancelar eventos; gestionar suscripciones y estados de publicación; programar en Redis el inicio y el fin de los eventos publicados; aplicar los permisos correspondientes y persistir la información en `undesparche_events`. | `Events` |
| Core Business Logic Layer | Core Business Logic | Event Management Subsystem | Campus Map Integration Module | Estructurar y procesar las coordenadas geográficas y los datos descriptivos de los eventos dentro del campus. | `Events` |
| Support & Integration Layer | Support & Integration Services | Asynchronous & Notification Subsystem | Message Queue Adapter | Recibir las publicaciones asíncronas de eventos e inventario mediante AMQP y almacenarlas en la cola para garantizar su entrega al consumidor. | Interacción con `NotificationsQueue` |
| Support & Integration Layer | Support & Integration Services | Asynchronous & Notification Subsystem | Background Notification Engine | Consumir los mensajes de la cola, construir los correos y solicitar su envío mediante Brevo. | `Notifications` |

**Aclaraciones sobre la organización**

- El servicio `Inventory` está implementado por dos módulos de la capa 3: Catálogo e Inventario de Equipos y Lógica y Temporizador de Reservas. Como ambos viven en el mismo servicio, su relación es interna y no se dibuja como dependencia.
- El servicio `Events` implementa el módulo Ciclo de Vida y Suscripción de Eventos. El mapa interactivo es responsabilidad de los clientes (capa 1); en el backend solo se validan y redondean las coordenadas.
- La gestión de perfiles e historial está implementada en Users, pero **el historial de préstamos todavía no tiene código asociado**.
- La sanción de usuarios (pasar de «Activo» a «Sancionado») la realiza un administrador a través de la API de Users. No es una llamada entre servicios.
- `NotificationsQueue` es infraestructura en tiempo de ejecución. Su código de publicación y consumo está en los módulos Publicador y Consumidor AMQP.
- El `LoadBalancer` (`events-lb`, HAProxy) es infraestructura en tiempo de ejecución en el camino de la API & Gateway Layer hacia `Events`, no un módulo del sistema: reparte las solicitudes entre las instancias de `Events` sin aportar código de negocio. No altera las reglas de dependencia entre capas, porque el enrutamiento del Gateway hacia `Events` sigue siendo una dependencia descendente de la capa 2 a la capa 3.
- `undesparche_users`, `undesparche_events` y `undesparche_inventory` son bases de datos independientes dentro del mismo servidor PostgreSQL, accedidas solo por sus módulos propietarios.
- Redis es infraestructura en tiempo de ejecución. Events usa su base de datos lógica `0` e Inventory la `1`; cada servicio solo lee y escribe sus propias claves.
- `FirebaseAuth`, `GoogleMapsAPI`, Firebase Storage y Brevo son servicios externos y no forman una capa.

### Reglas de dependencia

#### Reglas generales

**R1. Asignación única de módulos.** Cada parte de módulo pertenece a una sola capa. Un módulo funcional puede repartirse en varias capas, pero cada una de sus partes debe pertenecer a una única capa, y no pueden incorporarse módulos que no existan en la vista de descomposición.

**R2. Dependencia descendente.** La relación «allowed-to-use» fluye solo desde las capas superiores hacia las inferiores:

```text
1. Presentation Layer
        ↓
2. API & Gateway Layer
        ↓
3. Core Business Logic Layer
        ↓
4. Support & Integration Layer
```

**R3. Capas cerradas (strict layering).** Una capa solo puede utilizar la capa inmediatamente inferior; no se permite el salto de capas. Por ejemplo, los clientes no pueden invocar directamente Events, Inventory ni el Publicador AMQP: todas sus solicitudes de negocio pasan por el Enrutador API Gateway.

**R4. Prohibición de dependencias ascendentes.** Ningún módulo de una capa inferior puede importar, invocar o conocer módulos de una capa superior. Por ejemplo, el Motor de Notificaciones no consulta a Events ni a Inventory: la información necesaria para construir el correo viaja en el mensaje.

**R5. Dependencias dentro de una misma capa.** No se dibujan dependencias intracapa en esta vista. Cuando dos módulos pertenecen al mismo servicio, su relación es interna a ese servicio.

**R6. Separación entre autenticación y autorización.** La API & Gateway Layer autentica la solicitud, valida el ID Token y el dominio institucional. La autorización de cada operación pertenece a la Core Business Logic Layer. Que el Gateway consulte a Users para obtener o crear un usuario no le permite decidir permisos sobre eventos, implementos o reservas.

**R7. Encapsulamiento de la persistencia.** Cada servicio de dominio accede solo a su propia base de datos:

- Gestión de Perfiles e Historial → `undesparche_users`
- Ciclo de Vida y Suscripción de Eventos → `undesparche_events` y base de datos lógica `0` de Redis
- Catálogo e Inventario de Equipos y Lógica y Temporizador de Reservas → `undesparche_inventory` y base de datos lógica `1` de Redis

Ningún módulo puede consultar la base de datos de otro servicio.

**R8. Comunicación asíncrona mediante la capa de soporte.** Eventos e Inventario publican sus notificaciones mediante el Publicador AMQP. No se comunican directamente con el Motor de Notificaciones ni con Brevo. Cuando expira una clave en Redis, el servicio aplica el cambio de estado, publica el mensaje y continúa sin esperar el envío del correo.

**R9. Uso controlado de servicios externos.** El uso de `FirebaseAuth` y `GoogleMapsAPI` por parte de los clientes, y el de Firebase Storage por parte de Events e Inventory, no constituye un salto de capas, porque esos servicios no son módulos internos. La validación del token permanece en la capa 2 y las reglas de eventos e inventario en la capa 3.

**R10. Protección del contexto interno.** Los servicios de dominio aceptan los encabezados `X-From-Gateway` y `X-User-*` solo sobre el canal mTLS: cada servicio exige el certificado de cliente del Gateway, firmado por la CA interna, y rechaza conexiones en texto plano o sin ese certificado. La autenticación del emisor es criptográfica, lo que impide que un par en la misma red falsifique esos encabezados.

**R11. Ausencia de ciclos.** Las dependencias entre capas y entre módulos forman un grafo dirigido acíclico. Si una funcionalidad requiere que un módulo inferior invoque a uno superior, debe resolverse mediante interfaces de la capa correspondiente o mensajes asíncronos.

#### Dependencias permitidas entre módulos

| Dependencia | Interpretación en capas |
|---|---|
| Cliente Web / Cliente Móvil → Enrutador API Gateway | Dependencia descendente de la capa 1 hacia la capa 2. |
| Enrutador API Gateway → Gestión de Perfiles e Historial | Dependencia descendente hacia la capa 3 para obtener o crear el usuario. |
| Enrutador API Gateway → Ciclo de Vida y Suscripción de Eventos | Dependencia descendente para encaminar consultas, creación y actualización de eventos. |
| Enrutador API Gateway → Catálogo e Inventario de Equipos | Dependencia descendente para encaminar la administración de implementos y consultas del catálogo. |
| Enrutador API Gateway → Lógica y Temporizador de Reservas | Dependencia descendente para encaminar reservas y préstamos. |
| Ciclo de Vida y Suscripción de Eventos → Publicador y Consumidor Asíncrono | Dependencia descendente hacia la capa 4 para publicar notificaciones de eventos. |
| Catálogo e Inventario de Equipos y Lógica y Temporizador de Reservas → Publicador y Consumidor Asíncrono | Dependencia descendente hacia la capa 4 para publicar notificaciones de inventario y reservas. |

#### Matriz de dependencias permitidas

| Desde \ Hacia | Presentation | API & Gateway | Core Business Logic | Support & Integration |
|---|---|---|---|---|
| **Presentation** | — | Permitido | Prohibido | Prohibido |
| **API & Gateway** | Prohibido | — | Permitido | Prohibido |
| **Core Business Logic** | Prohibido | Prohibido | Prohibido | Permitido |
| **Support & Integration** | Prohibido | Prohibido | Prohibido | Solo dependencias intracapa definidas |

#### Dependencias prohibidas

- Cliente Móvil → Ciclo de Vida y Suscripción de Eventos directamente, porque saltaría la validación del Gateway.
- Cliente Web → Publicador y Consumidor Asíncrono, porque la presentación no debe conocer los mecanismos de mensajería.
- Enrutador API Gateway → Motor de Notificaciones, porque saltaría la capa de negocio y la cola de mensajes.
- Motor de Notificaciones → Lógica y Temporizador de Reservas, porque constituiría una dependencia ascendente.
- Catálogo e Inventario de Equipos → `undesparche_events`, porque rompería el encapsulamiento de datos de cada servicio.
- Ciclo de Vida y Suscripción de Eventos → Brevo directamente, porque el envío de correos pertenece exclusivamente al Motor de Notificaciones.
- Gestión de Perfiles e Historial → Catálogo e Inventario de Equipos para modificar disponibilidad, porque invertiría la dependencia de inventario hacia usuarios y podría producir un ciclo.

---
### Estructura de descomposición (Decomposition Structure)

#### Diagrama de descomposición

![Diagrama de descomposición con Subscription Rate Limiter](images/diagrama_descomposition.png)

#### Descripción de subsistemas y módulos

La vista de descomposición organiza el sistema **UNDesparche** en **4 dominios funcionales** (responsabilidades de negocio) y **1 agrupación de módulos transversales** (clientes y enrutamiento de entrada), reflejando la estructura modular implementada en el código fuente:

##### 1. «Funcionalidad» Gestión de Eventos y Campus
Agrupa los módulos encargados de administrar las actividades universitarias y su ubicación geográfica dentro de la ciudad universitaria.
* **Mapa Interactivo del Campus:** Subsistema encargado de la representación geoespacial de los eventos y puntos de interés del campus.
  * *Módulos:* `CampusMap` (frontend web) y `campus_map_screen` (aplicación móvil).
* **Ciclo de Vida y Suscripción de Eventos:** Subsistema que gestiona la creación, actualización, publicación y suscripción/desuscripción (incluyendo invitados) de eventos.
  * *Módulos:* `events_service` (lógica de dominio y tareas en segundo plano en Django) y `eventos web-móvil` (vistas y gestión de estado en los clientes).

#####  2. «Funcionalidad» Inventario y Reservas
Agrupa los módulos responsables de administrar los implementos deportivos/recreativos y controlar su ciclo de préstamo.
* **Catálogo e Inventario de Equipos:** Subsistema encargado del registro, actualización, consulta, categorización y almacenamiento multimedia de los implementos disponibles.
  * *Módulos:* `inventory_service` (backend Django conectado a PostgreSQL y Firebase Storage) e `impl. móvil` (catálogo y filtros en Flutter).
* **Lógica y Temporizador de Reservas:** Subsistema que controla la solicitud de préstamos, validaciones de disponibilidad, aceptación de términos y conteo del tiempo activo de reserva.
  * *Módulos:* `inventory_service` (reglas de negocio de reservas) e `impl. móvil` (temporizador, alertas y gestión de reserva activa).

#####  3. «Funcionalidad» Notificaciones y Mensajería
Agrupa los módulos encargados de la comunicación desacoplada y el despacho de alertas por correo electrónico ante cambios de estado en eventos o reservas.
* **Motor de Notificaciones y Plantillas:** Subsistema dedicado al procesamiento de tareas de notificación, selección de plantillas, renderizado de contenido y envío efectivo de correos.
  * *Módulos:* `notifications_service: mailer/render`.
* **Publicador y Consumidor Asíncrono:** Subsistema que desacopla la emisión de eventos de negocio de su procesamiento mediante una cola de mensajería (broker).
  * *Módulos:* `notifications_publisher` (adaptadores de publicación en los servicios de eventos e inventario) y `consumer` (consumidor de mensajes en el servicio de notificaciones).

#####  4. «Funcionalidad» Usuarios, Acceso y Roles
Agrupa los módulos responsables de la identidad, control de acceso institucional y administración de perfiles de usuario.
* **Autenticación Firebase y Roles:** Subsistema encargado de validar el acceso exclusivo mediante correo institucional (`@unal.edu.co`), verificar tokens JWT y restringir vistas o acciones según el rol del usuario.
  * *Módulos:* `AuthContext`, `RoleGuard` y `Firebase`.
* **Gestión de Perfiles e Historial:** Subsistema que administra la consulta y edición de información de los usuarios, sus roles administrativos y su historial de préstamos/actividad.
  * *Módulos:* `users` (enrutamiento y lógica de gestión de usuarios) y `profile_screen` (interfaz de perfil e historial en móvil).

#####  5. «Módulos Transversales» Interfaz de Cliente y Enrutamiento API
Agrupa los módulos de presentación multiplataforma y el punto único de entrada hacia los servicios de dominio.
* **Cliente Web SPA:** Subsistema de interfaz web construido bajo una arquitectura **SPA (Single Page Application)** con renderizado del lado del cliente (**CSR**), eliminando el uso de SSR.
  * *Módulos:* `React + Vite - CSR`.
* **Cliente Móvil Nativo:** Subsistema de interfaz móvil multiplataforma estructurado bajo arquitectura limpia y gestión reactiva de estado.
  * *Módulos:* `(Flutter - BLoC)`.
* **Enrutador API Gateway:** Subsistema que actúa como fachada única de entrada para los clientes, realizando enrutamiento inverso (proxy), validación de autenticación y almacenamiento en caché de respuestas frecuentes (**sin realizar balanceo de carga**).
  * *Módulos:* `FastAPI Proxy y Caché`.

---

#### Responsabilidades de los módulos

* **Gestión de Eventos y Campus:**
  * *Mapa Interactivo del Campus (`CampusMap` / `campus_map_screen`):* Estructurar, renderizar y filtrar las coordenadas geográficas de los eventos dentro del campus universitario.
  * *Ciclo de Vida y Suscripción de Eventos (`events_service` / `eventos web-móvil`):* Permitir la creación, modificación, cancelación y consulta de eventos; gestionar suscripciones de usuarios e invitados y disparar avisos ante cambios de estado.
* **Inventario y Reservas:**
  * *Catálogo e Inventario de Equipos (`inventory_service` / `impl. móvil`):* Permitir el registro, actualización, consulta y baja de implementos, vincular sus imágenes en Firebase Storage y filtrarlos por categoría o disponibilidad.
  * *Lógica y Temporizador de Reservas (`inventory_service` / `impl. móvil`):* Procesar la solicitud de préstamo de un implemento disponible, activar el temporizador de vigencia y validar que un usuario no reserve implementos ya ocupados o exceda límites activos.
* **Notificaciones y Mensajería:**
  * *Motor de Notificaciones y Plantillas (`notifications_service: mailer/render`):* Seleccionar la plantilla correspondiente al tipo de evento o reserva, renderizar el cuerpo del mensaje y ejecutar el envío SMTP/correo electrónico al destinatario.
  * *Publicador y Consumidor Asíncrono (`notifications_publisher` / `consumer`):* Publicar mensajes de dominio hacia el *broker* de mensajería y consumirlos de forma asíncrona y ordenada para garantizar la entrega de notificaciones sin bloquear las peticiones principales.
* **Usuarios, Acceso y Roles:**
  * *Autenticación Firebase y Roles (`AuthContext` / `RoleGuard` / `Firebase`):* Validar el inicio de sesión mediante Firebase Authentication, verificar la pertenencia al dominio institucional y proteger rutas y operaciones según permisos administrativos o de estudiante.
  * *Gestión de Perfiles e Historial (`users` / `profile_screen`):* Persistir y consultar los datos del perfil de usuario, gestionar la asignación de roles desde el panel administrativo y mostrar el historial de préstamos realizados.
* **Interfaz de Cliente y Enrutamiento API:**
  * *Cliente Web SPA (`React + Vite - CSR`):* Renderizar en el navegador las vistas del catálogo de implementos, mapa de eventos, panel administrativo e interfaz de reservas, manteniendo el estado de sesión activo.
  * *Cliente Móvil Nativo (`Flutter - BLoC`):* Proveer la experiencia móvil nativa para explorar eventos, visualizar el mapa del campus, gestionar reservas activas y consultar el perfil.
  * *Enrutador API Gateway (`FastAPI Proxy y Caché`):* Recibir las peticiones HTTP de los clientes web y móvil, validar los tokens de identidad de Firebase, gestionar la caché de lectura y redirigir el tráfico hacia los servicios internos correspondientes (`events_service`, `inventory_service` y `users`).

---

#### Dependencias entre módulos (`depends-on`)

Para mantener la trazabilidad estructural de la arquitectura, se detallan las relaciones de dependencia entre los módulos del sistema:

| Módulo Origen | Depende de (`depends-on`) | Descripción de la Dependencia |
| :--- | :--- | :--- |
| **Cliente Web SPA** y **Cliente Móvil Nativo** | **Enrutador API Gateway** y **Autenticación Firebase** | Consumen la API REST unificada del Gateway adjuntando el token JWT obtenido desde el SDK de Firebase. |
| **Enrutador API Gateway** | **Ciclo de Vida de Eventos**, **Catálogo de Inventario**, **Gestión de Perfiles** y **Firebase** | Verifica la validez del token con Firebase y reenvía (proxy) las peticiones hacia los microservicios de dominio correspondientes. |
| **Ciclo de Vida de Eventos** (`events_service`) | **Publicador Asíncrono** (`notifications_publisher`) | Invoca el adaptador de publicación para encolar notificaciones cuando se crean, modifican o suscriben usuarios a eventos. |
| **Lógica de Reservas** (`inventory_service`) | **Publicador Asíncrono** (`notifications_publisher`) | Invoca el adaptador de publicación para encolar alertas al confirmar, recordar o finalizar una reserva de equipo. |
| **Motor de Notificaciones** (`mailer/render`) | **Consumidor Asíncrono** (`consumer`) | Recibe los eventos deserializados desde la cola de mensajería para ejecutar el renderizado y envío de correos. |
---

## Tácticas y patrones aplicados por atributo de calidad

Los laboratorios de seguridad, rendimiento y confiabilidad incorporan tácticas concretas. Los requerimientos originales siguen siendo objetivos del sistema, no evidencia de que ya se hayan satisfecho.

| Atributo de calidad | Táctica aplicada | Patrón / mecanismo | Laboratorio y alcance |
|---|---|---|---|
| Seguridad | Limitar conectividad lateral y proteger datos en tránsito entre servicios. | **Network Segmentation** en redes Docker internas y **Secure Channel** TLS/mTLS. Gateway se conecta a HAProxy con mTLS y HAProxy valida Events en TLS/mTLS. | **Lab 4 — Seguridad**, ampliado por Load Balancer, Redis y Secure Channel. |
| Rendimiento | Controlar la tasa de trabajo que alcanza los servicios aguas abajo y rechazar el exceso en el punto de entrada. | **Throttling** en Gateway, con ventana móvil de un segundo y límite configurable de 15 POST de suscripción por proceso; el exceso recibe `429` y `Retry-After`. | **Lab 5 — Rendimiento y escalabilidad.** Protege Events, EventsDB y RabbitMQ ante ráfagas; las mediciones comparativas y sus límites están en la [guía del laboratorio](docs/performance/README.md). |
| Rendimiento y escalabilidad | Mantener múltiples copias de la computación y distribuir solicitudes entre ellas. | **Load Balancer** con HAProxy 3.2 Round Robin, dos instancias Events con Gunicorn y EventsDB compartida. | La guía de [Load Balancer](docs/performance/load-balancer.md) documenta health checks, recursos, el escenario JMeter y las condiciones de aceptación. |
| Confiabilidad | Detectar fallos consecutivos de una dependencia, limitar el tiempo de espera y diferir el trabajo hasta su recuperación. | **Circuit Breaker** para Brevo (`notifications_service/app/circuit_breaker.py`), con estados Closed, Open y Half-Open; los mensajes diferidos esperan sin incrementar el contador de reintentos. | Implementado en `notifications_service`, con timeout de lectura de 5 s, umbral y cooldown configurables y el simulador `brevo_fault` (perfil `fault`) para inyectar `503`. |
| Confiabilidad | Detectar la caída del proceso activo mediante heartbeat y expiración de lease, y recuperar el procesamiento desde un checkpoint. | **Passive Redundancy (Warm Spare)**: una instancia de respaldo adquiere el liderazgo y reanuda el consumo de RabbitMQ. | El [laboratorio de confiabilidad](docs/Reliability/README.md) configura dos instancias; el Compose principal tiene una sola. La evidencia reporta un failover de 6,082 s con seis mensajes y envío simulado. |
---

# Guía de Despliegue y Ejecución

## Requisitos previos

* **Docker & Docker Compose:** Docker Desktop instalado y en ejecución con backend WSL 2.
* **Python 3.11+:** Para ejecutar scripts de sembrado y pruebas (opcional si se corre dentro de Docker).
* **Node.js 18+:** Solo si se desea ejecutar el frontend web fuera de Docker.
* **Flutter SDK (>= 3.24.0) & Android SDK:** Para compilar o ejecutar la aplicación móvil.

## Configuración de variables de entorno

Cada servicio cuenta con un archivo de ejemplo con valores por defecto listos para desarrollo local:

```bash
# Gateway
cp gateway/.env.example gateway/.env

# Frontend Web
cp frontend_web/.env.example frontend_web/.env

# Servicio de Usuarios
cp users_service/users_service/.env.example users_service/users_service/.env

# Servicio de Eventos
cp events_service/events_service/.env.example events_service/events_service/.env

# Servicio de Inventario
cp inventory_service/inventory_service/.env.example inventory_service/inventory_service/.env

# Servicio de Notificaciones
cp notifications_service/.env.example notifications_service/.env
```

> [!NOTE]
> El archivo `firebase_credentials.json` con la clave privada de servicio de Firebase Admin SDK debe colocarse en **tres** directorios, porque el Compose lo monta en cada uno: `gateway/`, `events_service/` e `inventory_service/`. El Gateway lo usa para validar los tokens de autenticación institucional; Events e Inventory lo usan para su integración con Firebase.

> [!NOTE]
> No hace falta generar certificados a mano: el servicio `certs-init` crea la CA interna y los certificados TLS/mTLS en `./certs` al ejecutar `docker compose up`, antes de que arranquen los demás servicios.

## Ejecución de la infraestructura con Docker Compose

Para construir y levantar todos los contenedores en segundo plano:

```bash
docker compose up -d --build
```

Esto levanta **12 servicios permanentes** en nueve redes segmentadas y ejecuta dos trabajos temporales de inicio (`certs-init` y `events-migrate`), que terminan tras completar su tarea:

Trabajos de inicio (se ejecutan una vez y terminan):
- `certs-init`: genera en `./certs` la CA interna y los certificados TLS/mTLS si faltan, antes de que arranquen los demás servicios. Es idempotente: no regenera nada si ya existen.
- `events-migrate`: ejecuta las migraciones de Events antes de levantar sus instancias.

Servicios permanentes:
1. `db`: PostgreSQL 15 con las 3 bases (`undesparche_users`, `undesparche_events`, `undesparche_inventory`).
2. `users`: Microservicio de usuarios (Django REST en puerto interno 8001).
3. `events`: Primera instancia de Events (Gunicorn en puerto interno 8002).
4. `events-replica`: Segunda instancia de Events, con la misma configuración y EventsDB.
5. `events-lb`: HAProxy 3.2 en el puerto interno 8080; distribuye Round Robin y no publica puertos al host.
6. `events-worker`: Único listener de expiraciones Events en Redis, con reconciliación cada 30 segundos.
7. `inventory`: Microservicio de inventario y reservas (puerto interno 8003).
8. `rabbitmq`: Broker AMQP y consola de gestión, ambos internos.
9. `notifications_service`: Consumidor de eventos y despachador de correos (puerto interno 8090).
10. `gateway`: API Gateway centralizado (FastAPI / Uvicorn en el puerto publicado 8000).
11. `frontend`: Aplicación web React (Vite / Node en el puerto publicado 5172).
12. `redis`: Redis 7 con notificaciones de expiración y bases lógicas separadas para Events e Inventory.

Solo se publican al host los puertos `5172` y `8000`. El servicio `brevo_fault` no arranca por defecto: solo se levanta con el perfil `fault` (`docker compose --profile fault up`) para inyectar fallos de Brevo en las pruebas del Circuit Breaker, y publica `127.0.0.1:8099`. La guía de [Load Balancer](docs/performance/load-balancer.md) incluye el diagrama actual y la verificación con JMeter.

## Poblado y sembrado de la base de datos

Antes de sembrar, **las cinco cuentas institucionales de la tabla deben existir en el proyecto de Firebase Authentication**. Cada persona puede iniciar sesión una vez con Google para crear su cuenta. Con los contenedores arriba y saludables, ejecuta el script para asignar roles y cargar eventos e implementos:

```bash
python seed_real_stack.py
```

## Cuentas preconfiguradas para pruebas

El script consulta los UIDs reales de esas cuentas en Firebase usando las credenciales del Gateway. Si falta una cuenta en Firebase, se detiene antes de modificar la base de datos e indica qué cuenta debe iniciar sesión. Los usuarios sembrados conservan el UID que entrega Google/Firebase:

| Correo Institucional | Nombre | Rol en el Sistema | Facultad |
| :--- | :--- | :--- | :--- |
| `dbarragang@unal.edu.co` | Deibyd Barragán | `SYS_ADMIN` (Administrador del Sistema) | Ingeniería |
| `vcanonc@unal.edu.co` | Víctor Cañón | `EVENT_ADMIN` (Administrador de Eventos) | Ingeniería |
| `jalzateco@unal.edu.co` | Julián Alzate | `IMPLEMENT_ADMIN` (Administrador de Implementos) | Ingeniería |
| `dvelasquezg@unal.edu.co` | David Velásquez | `COMMUNITY` (Miembro de la Comunidad) | Ingeniería |
| `smorales@unal.edu.co` | Santiago Morales | `COMMUNITY` (Miembro de la Comunidad) | Ingeniería |

*La aplicación móvil autentica estas cuentas con Google y Firebase. `Admin123*` es una contraseña local para el panel administrativo de Django, no sirve para iniciar sesión en la aplicación.*

## Registrarse y probar roles

Con los servicios activos, el profesor puede iniciar sesión en la aplicación web o móvil con su cuenta de Google `@unal.edu.co`. En el primer ingreso, el Gateway valida su identidad mediante Firebase y crea su usuario con el rol `COMMUNITY`. Este proceso no requiere ejecutar el sembrado de las cinco cuentas anteriores.

Para probar otro rol con esa misma cuenta, ejecuta desde la raíz del proyecto, en una terminal interactiva:

```bash
docker compose exec users python manage.py set_test_role
```

Escribe `LOCAL`, introduce el correo con el que se inició sesión y selecciona `COMMUNITY`, `EVENT_ADMIN`, `IMPLEMENT_ADMIN` o `SYS_ADMIN`. Para `IMPLEMENT_ADMIN` se solicita además la facultad. Revisa los datos y escribe la confirmación que muestra el comando. El UID real de Firebase se conserva; puedes repetir el procedimiento para probar otro rol.

El cambio puede tardar hasta 60 segundos en reflejarse por la caché del Gateway. Espera ese tiempo y recarga la aplicación, o ejecuta `docker compose restart gateway` para actualizarlo de inmediato. Usa esta herramienta únicamente con la base local de pruebas, pues permite conceder permisos administrativos. Consulta los detalles en la [guía de Users](users_service/README.md#cambiar-el-rol-de-una-cuenta-real-para-probar-el-sistema).

## Endpoints y puertos de acceso

| Servicio / Componente | URL de acceso local | Descripción |
| :--- | :--- | :--- |
| **Frontend Web** | [http://localhost:5172](http://localhost:5172) | Interfaz web de usuario y administración. |
| **API Gateway** | [http://localhost:8000](http://localhost:8000) | Puerta de enlace unificada de la API. |
| **Documentación Swagger** | [http://localhost:8000/docs](http://localhost:8000/docs) | OpenAPI interactiva del Gateway. |
| **Consola RabbitMQ (interna)** | `http://rabbitmq:15672` | Panel de administración accesible desde la red Docker `messaging`; no se publica al host. |
| **Servicio de Notificaciones (interno)** | `http://notifications_service:8090/health` | Healthcheck accesible desde la red Docker `messaging`; no se publica al host. |
| **Users Service (Interno)** | `https://users:8001` | API de usuarios, solo accesible desde la red `backend` por mTLS (no publicada al host). |
| **Events Service (interno)** | `https://events:8002` y `https://events-replica:8002` | Instancias de Events en `events_backend`, accesibles por TLS/mTLS y no publicadas al host. |
| **Inventory Service (Interno)** | `https://inventory:8003` | API de inventario, solo accesible desde la red `backend` por mTLS (no publicada al host). |
| **PostgreSQL (interno)** | `db:5432` | Base de datos accesible desde la red Docker `data`; no se publica al host. |

Estas direcciones internas se resuelven desde contenedores conectados a la red correspondiente; no son URLs de `localhost`. El perfil opcional `fault` publica además `127.0.0.1:8099` para su simulador de fallos.

---

## Ejecución de la aplicación móvil (Flutter)

La aplicación móvil (`mobile_app`) está desarrollada en **Flutter 3.24+** con arquitectura limpia (Clean Architecture + BLoC), HeroUI Mint design system y consumo directo del API Gateway.

### 1. Preparar dependencias
```bash
cd mobile_app
flutter pub get
```

### 2. Conexión con el entorno local (Teléfono Físico o Emulador)

* **En Teléfono Físico (conectado por USB con depuración habilitada):**
  Para que el dispositivo móvil alcance el API Gateway local a través del cable USB, redirige el puerto 8000:
  ```bash
  adb reverse tcp:8000 tcp:8000
  ```
  *(Alternativamente, puede configurarse la IP de red local del computador, e.g. `http://192.168.x.x:8000`, en `AppConfig.apiGatewayUrl`).*

* **En Emulador Android:**
  El emulador redirige automáticamente al host mediante `http://10.0.2.2:8000`.

### 3. Ejecutar la aplicación
```bash
# Ejecutar en modo desarrollo
flutter run

# O compilar el paquete APK para instalación manual
flutter build apk --debug
```

### 4. Ejecución de pruebas automatizadas en la app móvil
```bash
flutter test
```

---

## Comandos útiles

* **Ver registros de todos los contenedores en vivo:**
  ```bash
  docker compose logs -f
  ```
* **Ver registros de un servicio específico (ej. notificaciones o gateway):**
  ```bash
  docker compose logs -f notifications_service
  docker compose logs -f gateway
  ```
* **Detener los servicios:**
  ```bash
  docker compose down
  ```
* **Reinicio limpio eliminando volúmenes de base de datos:**
  ```bash
  docker compose down -v
  ```
