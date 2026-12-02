# pay_release: rppd_function.schema_table = '/q/pay' - fired once a payment is let through its two
# approvals; KEY and VALUE are the queue's message. It only prints, to rppd's console.
key = KEY.decode() if isinstance(KEY, bytes) else KEY
key = key.rsplit("/", 1)[-1]   # the request's own key: the queue's path and sequence before it
value = VALUE.decode() if isinstance(VALUE, bytes) else VALUE
print(f"payment {key} approved and released: {value}")
lines = ["Able to trigger Kafka, JMS (AMQP 1.0), MQTT 5,",
         "an HTTP(S) endpoint, ClickHouse,",
         "Apache DataFusion, PostgreSQL,",
         "another etcd queue - or drop a file into S3"]
width = max(len(l) for l in lines)
print("\033[1m+" + "-" * (width + 2) + "+")
for l in lines:
    print("| " + l.ljust(width) + " |")
print("+" + "-" * (width + 2) + "+\033[0m", flush=True)
