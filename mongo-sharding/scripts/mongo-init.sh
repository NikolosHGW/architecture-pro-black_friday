#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

docker compose up -d --wait --wait-timeout 120 configSrv shard1 shard2

init_replica_set() {
    local service=$1 port=$2 replica_set=$3 config_server=$4
    docker compose exec -T "$service" mongosh --quiet --port "$port" --eval "
        if (!db.getSiblingDB('local').system.replset.findOne()) {
            rs.initiate({
                _id: '$replica_set',
                configsvr: $config_server,
                members: [{_id: 0, host: '$service:$port'}]
            })
        }
        const deadline = Date.now() + 90000
        while (!db.hello().isWritablePrimary) {
            if (Date.now() >= deadline) throw new Error('$service: PRIMARY timeout')
            sleep(500)
        }
    "
}

init_replica_set configSrv 27017 config_server true
init_replica_set shard1 27018 shard1 false
init_replica_set shard2 27019 shard2 false

docker compose up -d --wait --wait-timeout 120 mongos_router
docker compose exec -T mongos_router mongosh --quiet --port 27020 --eval '
    sh.addShard("shard1/shard1:27018")
    sh.addShard("shard2/shard2:27019")
    sh.enableSharding("somedb")
    sh.shardCollection("somedb.helloDoc", {name: "hashed"})

    const users = db.getSiblingDB("somedb").helloDoc
    const result = users.bulkWrite(Array.from({length: 1000}, (_, age) => ({
        updateOne: {
            filter: {name: "ly" + age},
            update: {$setOnInsert: {age}},
            upsert: true
        }
    })))

    print("Добавлено документов: " + result.upsertedCount)
'

docker compose up -d --wait --wait-timeout 120 pymongo_api

total=$(docker compose exec -T pymongo_api python -c '
import json
from urllib.request import urlopen
with urlopen("http://localhost:8080/helloDoc/count", timeout=5) as response:
    print(json.load(response)["items_count"])
')

count_shard() {
    docker compose exec -T "$1" mongosh --port "$2" --quiet --eval 'db.getSiblingDB("somedb").helloDoc.countDocuments({})'
}

shard1=$(count_shard shard1 27018)
shard2=$(count_shard shard2 27019)
echo "API: $total, shard1: $shard1, shard2: $shard2"
if (( total < 1000 || shard1 <= 0 || shard2 <= 0 || shard1 + shard2 != total )); then
    echo "Ошибка проверки распределения документов" >&2
    exit 1
fi
