# Spec — redis-clone

> Qué debe hacer el sistema y por qué. Sin stack técnico: eso vive en `plan.md`.

## Contexto

El proyecto es un servidor compatible con Redis 2.2 ya iniciado, con la suite de
tests **oficial de Redis vendorizada y recortada** en `tests/`: 12 suites y 271
declaraciones de caso —algunas se repiten en bucle y otras se omiten según el entorno,
así que el total ejecutado se **mide con una corrida real**, no se deduce—. Hoy el
servidor implementa 31 comandos y **el corpus exige 91**: faltan 62, entre ellos todas
las familias de listas (incluidas sus variantes bloqueantes), conjuntos, conjuntos
ordenados y hashes, más `SORT`, transacciones, guardado en disco, reescritura del log
de append y replicación.

El estado medido es peor que "faltan comandos": en `unit/basic` pasan los 9 primeros
casos y el caso #010 (*Very big payload in GET/SET*) corta la conexión, lo que aborta
la suite entera antes de llegar a sus 54 casos. Las suites `unit/other`, `unit/sort`,
`unit/type/*`, `integration/aof` e `integration/replication` mueren en su primer caso.
`unit/protocol` y `unit/auth` pasan.

Quien lo pide es el responsable del proyecto: quiere un **clon de Redis que pase la
suite oficial completa**, trabajando con TDD —los tests ya existen y son la definición
de "hecho", no se escriben ni se tocan— y cerrar el hueco hasta que las 12 suites
terminen verdes.

Decisiones de alcance tomadas con el usuario (definen este documento):

1. El corpus que define "100%" son **las 12 suites vendorizadas** de `tests/`, no la
   suite completa del repositorio upstream de Redis.
2. "100%" **incluye** las suites de integración (`integration/aof`,
   `integration/replication`) y, con ello, persistencia y replicación; **excluye** la
   comprobación de fugas de memoria.
3. La semántica de referencia es **la que exige el corpus** (Redis 2.2), no la de un
   Redis moderno.

## Requisitos

### REQ-1 — Las 12 suites terminan completas y verdes

**Como** responsable del proyecto, **quiero** que el lanzador de las 12 suites termine
sin ningún caso fallido, **para** tener un criterio de "hecho" verificable y no
discutible.

**Criterios de aceptación**

- Dado el servidor construido, cuando se lanza el lanzador de las 12 suites omitiendo
  los casos de fugas de memoria, entonces el proceso sale con código 0.
- Dada cada una de las 12 suites (`unit/basic`, `unit/expire`, `unit/protocol`,
  `unit/auth`, `unit/other`, `unit/sort`, `unit/type/list`, `unit/type/set`,
  `unit/type/zset`, `unit/type/hash`, `integration/aof`, `integration/replication`),
  cuando se ejecuta suelto, entonces termina con el resumen `N tests, N passed,
  0 failed` y **sin** `SOURCE ERROR`, `EXCEPTION`, `TIMEOUT` ni el aviso de que la
  suite no completó.
- Dado el recuento de casos declarado en cada fichero de suite —incluidos los que se
  repiten en bucle—, cuando una suite termina, entonces el resumen informa de ese mismo
  total. El recuento exacto se fija con una **corrida base** sobre el servidor actual y
  se registra como línea base: no se deduce a mano. Ninguna suite puede "pasar"
  abortándose antes del final.
- Dado ese recuento, cuando se informa del progreso, entonces los casos de fugas de
  memoria no se cuentan como superados ni como pendientes: quedan fuera de la corrida
  (ver *Fuera de alcance*).
- Dado cualquier caso que falla por comparación de valores, cuando se ejecuta su suite,
  entonces la suite continúa hasta el final y el resumen cuenta ese caso como fallido.
- Dado cualquier caso que provoca un corte de la conexión, cuando se ejecuta su suite,
  entonces el runner conserva en su registro el número y el nombre del caso que causó la
  interrupción, y el lanzador de las 12 suites lo hace visible en vez de ocultarlo.
  (Que una excepción interrumpa la suite es comportamiento del arnés oficial de tests y
  no se modifica.)

### REQ-2 — Cargas grandes y acceso masivo sin romper la conexión

**Como** cliente de Redis, **quiero** guardar y leer valores de tamaño grande y miles
de claves sin que la conexión se caiga, **para** poder usar el servidor como almacén
real y no solo como juguete de pruebas.

**Criterios de aceptación**

- Dado un valor de 4 000 000 de bytes, cuando se escribe con `SET` y se lee con `GET`,
  entonces la respuesta devuelve los 4 000 000 de bytes idénticos y la conexión sigue
  viva para la siguiente orden.
- Dados 100 valores de tamaño aleatorio entre 1 y 100 000 bytes, cuando se leen de
  forma aleatoria 1000 veces, entonces cada lectura devuelve exactamente lo que se
  escribió.
- Dadas 10 000 claves numéricas escritas, cuando se leen en orden inverso, entonces
  cada lectura devuelve su propio valor y `DBSIZE` informa de 10 101.
- Dados valores enteros codificados como número, cuando se les aplica `APPEND` o
  `SUBSTR`, entonces el resultado es la concatenación o porción de texto esperada y no
  un valor numérico corrupto.

### REQ-3 — Expiración con tiempo de vida observable

**Como** usuario de Redis, **quiero** que las claves con tiempo de vida desaparezcan
solas y que el tiempo restante sea consultable, **para** no gestionar la caducidad a
mano.

**Criterios de aceptación**

- Dada una clave con `EXPIRE` de 5 segundos, cuando se consulta su tiempo de vida
  antes de expirar, entonces se informa un valor positivo; cuando pasa el plazo,
  entonces la clave deja de existir.
- Dada una clave con tiempo de vida, cuando se reescribe con `SET`, entonces el tiempo
  de vida queda descartado y la clave ya no caduca.
- Dada una clave con un plazo ya fijado, cuando se vuelve a fijar con `EXPIRE`, entonces
  se informa de que no se ha modificado y **el plazo anterior se conserva**.
- Dada una clave inexistente, cuando se pide su tiempo de vida, entonces se informa
  que no tiene tiempo de vida asignado (no un número inventado).
- Dado un plazo negativo o cero en `EXPIRE`/`EXPIREAT`, cuando se ejecuta, entonces la
  clave se elimina y se informa del resultado sin dejar la clave con estado
  intermedio.
- Dado `SETEX` con un plazo negativo, cuando se ejecuta, entonces se informa un error
  que menciona un plazo inválido y la base de datos queda inalterada.
- Dada una clave con tiempo de vida y un `SET`/`GETSET` sobre ella, cuando se comprueba
  el valor anterior, entonces se devuelve el valor viejo correcto.

### REQ-4 — Listas

**Como** usuario de Redis, **quiero** listas con inserción, extracción, recorte e
indexación, **para** usarlas como colas y pilas.

**Criterios de aceptación**

- Dado `RPUSH`/`LPUSH` sucesivo, cuando se lee con `LRANGE`, entonces los elementos
  aparecen en el orden de inserción esperado, incluidos los rangos con índices
  negativos y desbordados.
- Dada una lista, cuando se aplica `LPOP`/`RPOP`, entonces se extrae por el extremo
  correcto y la lista restante se actualiza; cuando la lista queda vacía, entonces la
  clave deja de existir.
- Dada una lista, cuando se aplica `LSET`, `LREM`, `LTRIM`, `LINDEX` o `LLEN`, entonces
  se observa el efecto exacto que define Redis sobre índices, recuentos de
  coincidencias y límites fuera de rango.
- Dada una clave de otro tipo, cuando se le aplica un comando de listas, entonces se
  informa un error de tipo incorrecto y la base de datos no se modifica.
- Dado un número de argumentos incorrecto, cuando se ejecuta un comando de listas,
  entonces se informa un error de aridad.

### REQ-5 — Conjuntos

**Como** usuario de Redis, **quiero** conjuntos con pertenencia, cardinalidad y
operaciones de conjunto, **para** modelar agrupaciones sin duplicados.

**Criterios de aceptación**

- Dado `SADD`, cuando se consulta `SCARD`, `SISMEMBER` y `SMEMBERS`, entonces el
  tamaño y la pertenencia son correctos y los duplicados no se añaden.
- Dados dos conjuntos, cuando se calculan `SDIFF`, `SINTER`, `SUNION` y sus variantes
  `*STORE`, entonces los resultados coinciden con la teoría de conjuntos y, en las
  variantes `*STORE`, el resultado queda almacenado bajo la clave destino.
- Dado un conjunto, cuando se aplica `SPOP`, `SRANDMEMBER`, `SREM` o `SMOVE`, entonces
  el conjunto resultante es el esperado, incluidos los casos con recuento negativo,
  vacío o con elemento inexistente.
- Dada una clave de otro tipo, cuando se le aplica un comando de conjuntos, entonces se
  informa un error de tipo incorrecto.

### REQ-6 — Conjuntos ordenados

**Como** usuario de Redis, **quiero** conjuntos ordenados por puntuación con rangos,
rango por puntuación y operaciones entre conjuntos, **para** resolver rankings y
tablas de posiciones.

**Criterios de aceptación**

- Dado `ZADD`, cuando se vuelve a añadir la misma palabra con otra puntuación, entonces la
  puntuación se actualiza sin duplicar el elemento, y `ZCARD`/`ZSCORE` lo reflejan.
- Dado un conjunto ordenado, cuando se consulta `ZRANGE`, `ZREVRANGE`, `ZRANGEBYSCORE`,
  `ZRANK`, `ZREVRANK`, `ZCOUNT`, `ZINCRBY` o `ZREM`, entonces se obtiene el orden, el
  puesto y el recorte esperados, incluidos los límites con paréntesis (exclusivo) y el
  orden alfabético en desempate.
- Dados dos conjuntos ordenados, cuando se aplican `ZUNIONSTORE` o `ZINTERSTORE` con
  ponderaciones y con agregación mínima o máxima, entonces la puntuación resultante es
  la esperada y el destino queda con los elementos elegidos.
- Dado un conjunto ordenado, cuando se pide un listado con las puntuaciones incluidas, o
  un rango por puntuación con desplazamiento y cuenta, entonces la respuesta trae ambas
  cosas en el orden y la posición correctos.
- Dada una puntuación infinita, cuando se añade y luego se consulta, entonces se
  conserva y se devuelve como infinito, no como un número.
- Dado un conjunto ordenado vacío o inexistente, cuando se consulta un rango, entonces
  se devuelve una respuesta vacía y no un error.
- Dada una clave de otro tipo, cuando se le aplica un comando de conjuntos ordenados,
  entonces se informa un error de tipo incorrecto.

### REQ-7 — Hashes

**Como** usuario de Redis, **quiero** hashes con campo y valor, **para** guardar
objetos pequeños sin serializarlos.

**Criterios de aceptación**

- Dado `HSET`/`HMSET`, cuando se consulta `HGET`, `HMGET`, `HGETALL`, `HKEYS`, `HVALS`
  o `HLEN`, entonces los pares campo/valor y su recuento son los esperados.
- Dado un hash, cuando se aplica `HDEL`, `HEXISTS`, `HSETNX` o `HINCRBY`, entonces se
  observa el efecto exacto, incluido el incremento sobre un campo inexistente y el
  error al incrementar un valor no numérico.
- Dados hashes pequeños y grandes, cuando se inspeccionan, entonces el servidor
  informa del tipo `hash` y de una codificación coherente con la del propio Redis.
- Dada una clave de otro tipo, cuando se le aplica un comando de hashes, entonces se
  informa un error de tipo incorrecto.

### REQ-8 — Ordenación y proyección de listas y conjuntos

**Como** usuario de Redis, **quiero** ordenar y proyectar el contenido de listas,
conjuntos y conjuntos ordenados, **para** consultar datos derivados sin traerlos todo
al cliente.

**Criterios de aceptación**

- Dada una lista o un conjunto, cuando se aplica `SORT`, entonces el resultado viene
  ordenado numéricamente o alfabéticamente según `ASC`/`ALPHA`, ascendente o
  descendente según `DESC`.
- Dado `SORT` con `BY` apuntando a una clave o a un campo de hash, cuando se ejecuta,
  entonces el orden se decide por el valor indicado y no por el elemento.
- Dado `SORT` con `GET` (clave, campo de hash o `#`), cuando se ejecuta, entonces la
  respuesta proyecta los valores indicados, incluidos los inexistentes (que se
  ignoran).
- Dados `LIMIT` con desplazamiento y cuenta, incluidos valores negativos y cuenta cero,
  cuando se ejecuta, entonces se devuelve el subconjunto correcto.
- Dado `SORT` con `STORE`, cuando se ejecuta, entonces el resultado queda en la clave
  destino; dado un conjunto ordenado como origen, entonces se ordena por puntuación e
  incluye los valores `+inf`/`-inf` tratados como Redis los trata.
- Dada una lista de 10 000 elementos ordenada repetidamente, cuando se completa la
  secuencia del corpus, entonces cada ordenación termina dentro del tiempo que permite
  el lanzador de suites.

### REQ-9 — Transacciones

**Como** usuario de Redis, **quiero** agrupar órdenes en una transacción, **para**
que se ejecuten juntas o no se ejecuten.

**Criterios de aceptación**

- Dado `MULTI`, cuando se encolan varias órdenes, entonces cada una se acepta con una
  confirmación de encolado y ninguna se ejecuta todavía; cuando se ejecuta `EXEC`,
  entonces se aplican en orden y se devuelve el listado de resultados en el mismo
  orden.
- Dada una transacción abierta, cuando se ejecuta `DISCARD`, entonces se descartan las
  órdenes encoladas, la transacción termina y la conexión vuelve al estado normal
  (una orden siguiente se ejecuta de inmediato).
- Dado un comando de transacción con número de argumentos incorrecto encolado, cuando
  se ejecuta `EXEC`, entonces se informa del error sin dejar la conexión inutilizable.

### REQ-10 — Persistencia y recuperación

**Como** operador, **quiero** que los datos sobrevivan a un reinicio, **para** no
perder el estado al reiniciar el servidor.

**Criterios de aceptación**

- Dada una base de datos con los cinco tipos de valor, cuando se guarda y se recarga el
  servidor, entonces todos los valores se recuperan con su tipo y contenido
  originales.
- Dado un guardado en segundo plano solicitado, cuando se consulta la información del
  servidor, entonces puede saberse si está en curso y cuándo termina: los casos esperan
  los campos `bgsave_in_progress` y `bgrewriteaof_in_progress`. Los datos escritos
  durante el volcado se conservan tras recargar.
- Dado un servidor arrancado con el log de append activado, cuando se reescribe ese log
  y se recarga desde él, entonces el contenido recuperado es el mismo que había antes.
- Dada una clave con tiempo de vida, cuando se guarda, se recarga y se vuelve a
  reescribir el log de append, entonces el tiempo restante sigue siendo el
  correspondiente (no se reinicia ni se pierde).
- Dada una base de datos completa, cuando se obtiene una huella determinista del
  contenido y se recarga, entonces la huella posterior es idéntica. *(Este criterio solo
  es verificable si el intérprete Tcl del entorno dispone del paquete de suma de
  comprobación; si no dispone de él, el corpus omite esos casos y el criterio se
  verifica por recuperación de contenido.)*

### REQ-11 — Validación y reparación del log de append

**Como** operador, **quiero** comprobar y reparar un log de append corrupto, **para**
recuperar un servidor que no arranca por un fichero truncado.

**Criterios de aceptación**

- Dado un log de append con una transacción sin terminar, cuando se arranca el
  servidor, entonces **no** llega a aceptar conexiones y deja constancia en su salida
  de que el fichero terminó de forma inesperada.
- Dado un log de append con la última orden truncada, cuando se arranca el servidor,
  entonces no arranca y deja constancia de formato incorrecto al leer el log.
- Dado un log de append corrupto, cuando se arranca, entonces la **primera línea de la
  salida sigue identificando el proceso** (el arnés la usa para saber su número antes de
  decidir que el arranque fue defectuoso), el aviso del fallo es la **última línea**, y
  en ningún caso se emite el aviso de listo para aceptar conexiones.
- Dado ese mismo fichero corrupto, cuando se pasa a la utilidad de comprobación del log
  de append, entonces informa de que no es válido; cuando se pasa con la opción de
  reparación y confirmación, entonces trunca el fichero e informa de que la truncación
  se realizó correctamente.
- Dado el fichero ya reparado, cuando se arranca el servidor, entonces sí arranca y
  recupera las órdenes que eran legibles, descartando la truncada.

### REQ-12 — Replicación maestro→esclavo e información del servidor

**Como** operador, **quiero** poder esclavizar un servidor y conocer su estado,
**para** tener una réplica y poder monitorizarlo.

**Criterios de aceptación**

- Dado un servidor recién arrancado, cuando se consulta su rol, entonces se informa de
  que es maestro.
- Dado un maestro con una clave, cuando un segundo servidor se esclaviza de él,
  entonces el esclavo pasa a rol de esclavo, el estado del enlace pasa a "up" y la
  clave del maestro se replica en el esclavo.
- Dado el maestro y el esclavo sincronizados, cuando se escribe en el maestro, entonces
  el cambio se refleja en el esclavo de inmediato.
- Dado un esclavo, cuando se consulta su información, entonces se puede leer el estado
  del enlace hacia el maestro (`master_link_status`) y su rol (`role`), y **cada campo va
  precedido de un fin de línea**: el arnés localiza los campos con una expresión que exige
  ese separador delante del nombre.

### REQ-13 — Protocolo, aridad y mensajes de error compatibles

**Como** cliente de Redis, **quiero** que el servidor responda a peticiones malformed y
a órdenes mal construidas con los mismos errores y tipos que Redis, **para** que mi
código de cliente no dependa del servidor concreto.

**Criterios de aceptación**

- Dada una petición vacía, cuando se envía, entonces el servidor responde sin cerrar la
  conexión de forma abrupta.
- Dado un encabezado de número de argumentos negativo, una carga útil demasiado grande,
  o una orden multi-argumentos no seguida de sus argumentos, cuando se envían, entonces
  el servidor informa de un error y **sigue vivo** atendiendo la siguiente petición.
- Dada una orden con número de argumentos incorrecto, cuando se envía, entonces se
  informa de error de aridad.
- Dada una clave de un tipo, cuando se le aplica un comando de otro tipo, entonces el
  mensaje de error indica que el valor no es del tipo correcto.
- Dado cualquier error, cuando se informa, entonces el mensaje lleva el prefijo `ERR` y
  conserva las subcadenas que comprueban los casos (`*wrong kind*`, `*is negative*`,
  `*not an integer*`, `*invalid expire*`, `*invalid password*`,
  `*operation not permitted*`, `*wrong number*`): **ningún mensaje puede cambiar de
  prefijo**, porque los casos emparejan el prefijo literal.
- Dado un índice de base de datos fuera de rango, cuando se selecciona, entonces se
  informa de un error que menciona que el índice es inválido.
- Dado un servidor con contraseña requerida, cuando se envía una contraseña errónea,
  entonces se rechaza; cuando se envía cualquier otra orden antes de autenticarse,
  entonces se informa de que es necesario autenticarse; cuando se envía la contraseña
  correcta, entonces las órdenes posteriores se ejecutan.
- Dado un comando desconocido, cuando se envía, entonces se informa de error de comando
  desconocido.

### REQ-14 — Contrato de arranque, configuración y estabilidad bajo estrés

**Como** herramienta de arranque automático, **quiero** que el servidor arranque con la
configuración que le paso y anuncie que está listo, **para** poder integrarlo sin
sondeos a ciegas.

**Criterios de aceptación**

- Dado un fichero de configuración con puerto, carpeta de trabajo, contraseña y modo de
  log de append, cuando se arranca el servidor con él, entonces escucha en el puerto
  pedido, escribe sus ficheros en la carpeta pedida y activa el modo pedido.
- Dado el arranque, cuando el servidor termina de iniciar, entonces su primera línea de
  salida identifica su proceso y emite después el aviso de que está listo para aceptar
  conexiones.
- Dado un puerto ya en uso, cuando se arranca, entonces el servidor lo hace constar en
  vez de quedarse colgado sin salida.
- Dado un servidor en marcha, cuando se envían 100 000 órdenes por una conexión sin
  esperar respuesta una a una, entonces todas se procesan y la conexión permanece
  estable.
- Dado un servidor con varias bases de datos, cuando se selecciona una distinta de la
  cero, entonces las claves escritas quedan aisladas de las demás.

### REQ-15 — Extracción bloqueante de listas

**Como** usuario de Redis, **quiero** esperar a que aparezca un elemento en una lista en
vez sondear, **para** montar colas de trabajo sin gasto de consultas.

**Criterios de aceptación**

- Dada una extracción bloqueante sobre una lista inexistente o vacía, cuando otro cliente
  escribe en esa lista, entonces la extracción se completa con la clave y el elemento
  esperados, sin que el servidor haya tenido que ser sondeado.
- Dadas dos listas, una vacía y otra con elementos, cuando se pide extracción bloqueante
  por ambas en orden, entonces se atiende de la primera que tenga elementos.
- Dada una extracción bloqueante con un plazo, cuando el plazo vence sin llegar elemento
  alguno, entonces se responde con vacío y la conexión sigue siendo utilizable.
- Dada una extracción bloqueante sobre una clave que no es una lista, cuando se ejecuta,
  entonces se informa un error que menciona que el valor es de otra clase y la conexión
  sigue viva.
- Dado un plazo negativo o no numérico, cuando se ejecuta la extracción, entonces se
  informa un error que menciona que el plazo es negativo o que no es un entero.

## Fuera de alcance

- **La comprobación de fugas de memoria.** Los casos `Check for memory leaks (pid N)` que
  el arnés de tests inserta en cada servidor arrancado quedan excluidos de la corrida
  (se niega su etiqueta). Motivo: en macOS la herramienta del sistema no puede inspeccionar
  un proceso sin privilegios —verificado en esta máquina— por lo que ese caso no es
  alcanzable sin ejecutar la corrida con privilegios de administrador.
- **Todo lo que no invoque el corpus.** Ninguna de las 12 suites usa `MONITOR`,
  `OBJECT`, `SLOWLOG`, `PUBLISH`/`SUBSCRIBE`, `SCRIPT`, `CLUSTER` ni las órdenes
  administrativas restantes del catálogo de Redis 2.2; sin criterio observable que las
  verifique, no se implementan en este cambio. La decisión 1A fija el corpus, no el
  catálogo completo, como definición de "hecho".
- **El resto de la suite oficial upstream.** No se descargan ni ejecutan las suites que
  no están vendorizadas (sentinel, cluster, y el resto de `tests/unit` de una versión
  completa de Redis).
- **Semántica de Redis moderna.** Nada de RESP3, flujos (*streams*), scripting,
  expiración por campo, ni opciones de órdenes introducidas después de Redis 2.2.
- **Modificar los tests.** Ningún fichero de `tests/` se edita, arregla ni sustituye:
  son la definición de "hecho" y la fuente de la verdad del criterio de aceptación.
- **Interoperabilidad de disco con Redis real.** Los casos del corpus comparan el
  servidor consigo mismo; no se pide que los ficheros de instantánea o de log de append
  sean legibles por un Redis oficial ni viceversa.
- **Memoria virtual, límite de memoria y políticas de evicción**, cifrado en tránsito y
  clustering.
- **Rendimiento como objetivo en sí mismo.** Solo se exige no exceder el tiempo del
  lanzador en los casos de estrés que ya existen en el corpus; no se hacen mediciones ni
  optimizaciones sin un caso que lo justifique.

## Riesgos

- **El conteo efectivo depende del entorno.** Una declaración de caso de `unit/other` se
  repite tres veces con datos distintos y otras dos se auto-omituen si al intérprete de
  tests le falta un paquete opcional de suma de comprobación. Impacto: la puerta de REQ-1
  se mide sobre los casos que realmente se ejecutan, y hay que evitar que "pasar"
  signifique "no se ejecutó".
- **Abortos en cadena.** Hoy un solo caso corta la conexión y la suite entera se queda
  sin informe. Ya se ha localizado la causa (el servidor da por terminada la conexión
  cuando una orden llega partido en varios fragments de red), pero hasta que se arregle
  el progreso de las demás suites es invisible y el riesgo de creer que algo pasa cuando
  no se ha ejecutado es alto.
- **Corrida lenta.** `unit/other` envía 100 000 órdenes por tubería y `unit/sort` hace
  100 ordenaciones de 10 000 elementos. Con el tiempo límite actual por suite hay riesgo
  de timeouts que se confundan con fallos funcionales.
- **Colisiones de entorno en las suites de integración.** Arrancan varios servidores en
  puertos consecutivos a partir del 16379 y comparten carpeta temporal; procesos
  residuales de corridas anteriores pueden falsear el resultado.
- **Herramienta inexistente.** `integration/aof` invoca un ejecutable de comprobación del
  log de append (`./redis-check-aof`) que hoy no existe en el repositorio: sin él, dos de
  sus 8 casos no pueden pasar y REQ-1 es inalcanzable.
- **Regresión por ampliación.** Pasar de 31 a 91 comandos más persistencia y replicación
  toca el mismo código del servidor y la misma forma de representar los valores. El corte
  actual con cargas de 1 MB ya ocurre hoy; cualquier ampliación mal hecha puede devolver
  suites a "aborta en el caso #1".
- **Fuga de privilegios en la exclusión.** Que la comprobación de fugas quede fuera es
  una decisión de alcance, no una afirmación de que el servidor no fuga: si más adelante
  se ejecuta la corrida con privilegios, esos casos volverían a entrar.

## Preguntas abiertas

Ninguna bloqueante. Las tres decisiones de alcance que bloqueaban el diseño están
resueltas y registradas en *Contexto*: corpus = las 12 suites vendorizadas, "100%"
incluye integración y excluye la comprobación de fugas, semántica de referencia = la que
exige el corpus (Redis 2.2).
