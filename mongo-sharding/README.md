# Задание № 2. Шардирование MongoDB

## Первый запуск

Нужны Docker с Compose v2, поддерживающим `up --wait --wait-timeout`, Bash и
свободный порт 8080. Выполните из корня репозитория

```bash
cd mongo-sharding
docker compose config --quiet
./scripts/mongo-init.sh
docker compose ps
```

Скрипт сам запускает контейнеры. Сначала он ждёт ответа от трёх процессов
`mongod`, инициализирует replica set и ждёт избрания каждого узла в PRIMARY.
Затем запускает `mongos`, регистрирует оба шарда и включает шардирование
`somedb.helloDoc`. После загрузки данных скрипт запускает API и сверяет
общее количество документов из API с суммой результатов на двух шардах.
В итоге все пять сервисов должны иметь статус `healthy`.

Скрипт можно повторить. Он добавляет недостающие записи по имени через
`upsert` с `$setOnInsert`, сохраняя существующие документы. Например, у
`ly42` при первой загрузке будет числовое поле `age` со значением `42`.

## Проверка

```bash
curl -fsS http://localhost:8080/
curl -fsS http://localhost:8080/helloDoc/count
curl -fsS http://localhost:8080/helloDoc/users/ly42
```

На [главной странице](http://localhost:8080/) проверьте `mongo_topology_type`
(`Sharded`), `mongo_is_mongos` (`true`) и `collections.helloDoc.documents_count`.
Поле `shards` содержит адреса шардов. Общее количество документов показывает
поле `items_count` в ответе [GET /helloDoc/count](http://localhost:8080/helloDoc/count).
После первой загрузки ожидается такой ответ

```json
{"status": "OK", "mongo_db": "somedb", "items_count": 1000}
```

Все маршруты доступны в [Swagger UI](http://localhost:8080/docs).

Для проверки распределения выполните `mongosh` непосредственно на каждом шарде

```bash
docker compose exec -T shard1 mongosh --port 27018 --quiet <<'EOF'
use somedb
db.helloDoc.countDocuments({})
EOF

docker compose exec -T shard2 mongosh --port 27019 --quiet <<'EOF'
use somedb
db.helloDoc.countDocuments({})
EOF
```

На каждом шарде должно быть больше нуля документов. Сумма двух чисел должна
совпадать с `items_count` и быть не меньше 1000. Например, 492 + 508 = 1000.

## Остановка и повторный запуск

```bash
docker compose down
```

Именованные тома сохраняют метаданные в `/data/configdb` и данные каждого
шарда в `/data/db`. Для запуска с этими томами достаточно выполнить

```bash
docker compose up -d --wait --wait-timeout 120
```

Для полного сброса используйте `docker compose down -v` только если готовы
удалить **все данные стенда**. После сброса повторите первый запуск.
