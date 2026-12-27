# Задание № 4. Кеширование

[Схема стенда](../diagrams/03-caching.drawio) включает два шарда MongoDB
по три узла, конфигурационный сервер, роутер, API и один Redis Standalone.
Приложение `kazhem/pymongo_api:1.0.0` кеширует ответ `GET /helloDoc/users`
в Redis на 60 секунд. На хост опубликован только порт API 8080.

## Запуск

Если порт 8080 занимает API задания № 3, из корня репозитория выполните
`docker compose -f mongo-sharding-repl/compose.yaml stop pymongo_api`.

Запустите стенд из корня репозитория

```bash
cd sharding-repl-cache
docker compose config --quiet
./scripts/mongo-init.sh
docker compose ps
```

Скрипт инициализирует MongoDB и загружает 1000 документов в `somedb.helloDoc`.
Compose ждёт готовности `mongos_router` и `redis` перед запуском API.
У всех десяти контейнеров должен быть статус `healthy`.
Остальные команды выполняйте из `sharding-repl-cache/`.

## Проверка API и Redis

```bash
docker compose exec -T redis redis-cli PING
curl -fsS http://localhost:8080/
echo
curl -fsS http://localhost:8080/helloDoc/count
echo
curl -fsS http://localhost:8080/helloDoc/users/ly42
echo
```

Redis должен ответить `PONG`. В ответе [API](http://localhost:8080/)
проверьте `cache_enabled: true`, `mongo_topology_type: "Sharded"` и оба шарда.
Поле `items_count` должно быть не меньше 1000. Эти запросы не заполняют кеш
списка пользователей.

## Измерение времени запросов

Перед замером убедитесь, что кеш пуст

```bash
docker compose exec -T redis redis-cli DBSIZE
```

Ожидается `0`. Если запрос к списку уже выполнялся, подождите 61 секунду
без обращений к `/helloDoc/users` и проверьте снова. Очищать Redis вручную
не требуется.

Выполните весь блок сразу. Счётчики Redis до и после серии помогут
подтвердить, что приложение обращается к кешу.

```bash
docker compose exec -T redis redis-cli INFO stats | grep '^keyspace_'
for i in 1 2 3 4 5 6; do
    curl -fsS -o /dev/null -w "№$i HTTP %{http_code}  %{time_total} s  %{size_download} bytes\n" \
        http://localhost:8080/helloDoc/users
done
docker compose exec -T redis redis-cli INFO stats | grep '^keyspace_'
key=$(docker compose exec -T redis redis-cli --scan --pattern 'api:cache:*')
echo "$key"
docker compose exec -T redis redis-cli TTL "$key"
```

- Все шесть ответов должны иметь статус HTTP 200. `curl` выводит полное
  время получения ответа в секундах, включая загрузку тела.
- Запрос № 1 с холодным кешем занимает около секунды из-за задержки
  в обработчике приложения. Запросы № 2–6 должны занимать **менее 0,100 с**
  каждый, пока ключ действует.
- В Redis увеличатся `keyspace_misses` и `keyspace_hits`. Последние две
  строки покажут ключ `api:cache:*` и оставшийся TTL в секундах (от 1 до 60).
  Счётчики учитывают операции с ключами, поэтому их прирост может отличаться
  от количества HTTP-запросов.

## Проверка MongoDB

Проверьте ключ шардирования, размещение данных и состояние участников

```bash
docker compose exec -T mongos_router mongosh --quiet --port 27020 --eval '
    const config = db.getSiblingDB("config")
    const collection = config.collections.findOne({_id: "somedb.helloDoc"})
    printjson({key: collection.key, shards: config.chunks.distinct("shard", {uuid: collection.uuid})})
'
docker compose exec -T configSrv mongosh --port 27017 --quiet --eval 'rs.status().members.map(m => [m.name, m.stateStr, m.health])'
docker compose exec -T shard_1_1 mongosh --port 27018 --quiet --eval 'rs.status().members.map(m => [m.name, m.stateStr, m.health])'
docker compose exec -T shard_2_1 mongosh --port 27019 --quiet --eval 'rs.status().members.map(m => [m.name, m.stateStr, m.health])'
```

Ожидаются ключ `{name: "hashed"}` и два шарда `shard1` и `shard2`.
Конфигурационный сервер состоит из одного PRIMARY. В каждом шарде должны
быть один PRIMARY и два SECONDARY, у всех участников `health` равен 1.

Проверьте локальное количество документов на всех шести узлах

```bash
for shard in 1 2; do
    port=$((27017 + shard))
    for node in 1 2 3; do
        docker compose exec -T "shard_${shard}_${node}" mongosh --quiet \
            "mongodb://localhost:$port/somedb?directConnection=true&readPreference=secondaryPreferred" \
            --eval 'print(db.hello().me, db.hello().isWritablePrimary ? "PRIMARY" : "SECONDARY", db.helloDoc.countDocuments({}))'
    done
done
```

После репликации все три узла одного шарда должны показывать одинаковое
положительное количество. Для сверки с `/helloDoc/count` сложите только
результаты двух PRIMARY. Например, 492 + 508 = 1000.

## Остановка и повторный запуск

```bash
docker compose stop
```

Для повторного запуска с сохранёнными данными выполните `./scripts/mongo-init.sh`.
