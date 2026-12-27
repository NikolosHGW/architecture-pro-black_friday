#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

docker compose up -d --wait --wait-timeout 120 configSrv \
    shard_1_1 shard_1_2 shard_1_3 shard_2_1 shard_2_2 shard_2_3

shard1_hosts=shard_1_1:27018,shard_1_2:27018,shard_1_3:27018
shard2_hosts=shard_2_1:27019,shard_2_2:27019,shard_2_3:27019

init_replica_set() {
    local replica_set=$1 hosts=$2 config_server=$3
    docker compose exec -T configSrv mongosh --quiet --host "${hosts%%,*}" --eval "
        const hosts = '$hosts'.split(',')
        if (!db.getSiblingDB('local').system.replset.findOne()) {
            rs.initiate({
                _id: '$replica_set',
                configsvr: $config_server,
                members: hosts.map((host, _id) => ({_id, host}))
            })
        }
        const deadline = Date.now() + 90000
        while (true) {
            const members = rs.status().members
            const count = state => members.filter(m => m.health === 1 && m.stateStr === state).length
            if (members.length === hosts.length && count('PRIMARY') === 1 &&
                count('SECONDARY') === hosts.length - 1) {
                print('$replica_set: ' + members.map(m => m.name + ' ' + m.stateStr).join(', '))
                break
            }
            if (Date.now() >= deadline) throw new Error('$replica_set: replica set timeout')
            sleep(500)
        }
    "
}

init_replica_set config_server configSrv:27017 true
init_replica_set shard1 "$shard1_hosts" false
init_replica_set shard2 "$shard2_hosts" false

docker compose up -d --wait --wait-timeout 120 mongos_router
docker compose exec -T mongos_router mongosh --quiet --port 27020 --eval "
    sh.addShard('shard1/$shard1_hosts')
    sh.addShard('shard2/$shard2_hosts')
" --eval '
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
