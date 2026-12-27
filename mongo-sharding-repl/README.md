# Задание № 3. Репликация MongoDB

## Первый запуск

Из корня репозитория выполните

```bash
cd mongo-sharding-repl
docker compose config --quiet
./scripts/mongo-init.sh
docker compose ps
```

Скрипт запускает узлы, инициализирует три replica set и ждёт готовности всех
участников. Затем через `mongos` регистрирует оба шарда, включает шардирование
`somedb.helloDoc` по ключу `{ name: "hashed" }` и загружает 1000 документов.

## Остановка и повторный запуск

Остановите контейнеры с сохранением данных

```bash
docker compose stop
```

Для повторного запуска и проверки сохранённых данных выполните

```bash
./scripts/mongo-init.sh
```
