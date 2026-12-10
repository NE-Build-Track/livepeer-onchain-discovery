# livepeer-onchain-discovery

Turns the Livepeer chain into a discovery source. It reads the bonded pool on
Arbitrum, keeps the active orchestrators with a service URI in the AI Service
Registry, and hands them to livepeer/node's discovery collector as sources. It
serves the collector's inventory at `GET /discovery` in livepeer/node's contract
([schema](https://github.com/livepeer/node/blob/cafa3cee13d98e183ffeae27e10c2f31a75547cf/docs/discovery.schema.json)).
It can also poll other discovery services beside the chain, as an addendum
(`--addendum`). Its one rule of its own is about those: an addendum entry is
dropped when a chain source published runners under the same address. Probing,
validation, caching, merging and eviction are node's.

## Combining it with other sources

An addendum is the in-process way. `--addendum` takes discovery services, such
as an aggregator that lists orchestrators whose own `/discovery` does not
answer. Each is polled like a chain source, and its entries fill in the
addresses no chain source published. Where a chain source did publish an
address, the chain's runners are served and the addendum's entries for that
address are dropped, even when they are newer. An addendum is not a list of
orchestrators to probe.

livepeer/node's `livepeer-discovery` combines sources too. It takes a static `Nodes`
list, and each entry may be an orchestrator or another discovery service. To
serve the chain together with a curated list, run node's discovery in front and
list this service among its `Nodes`; consumers read node's discovery. This
service's runners pass through unchanged, and when two sources list the same
runner, the newer stamp wins.

That arrangement needs two settings:

- **`Grants` in node's discovery.** Node refuses loopback, private and
  link-local addresses unless they are granted, so when this service sits on a
  private network, its address or subnet goes in node's `Grants`.
- **Short intervals on both.** A runner's stamp ages in both caches. At the
  defaults (5 minutes here and 5 minutes in node) it can pass 10 minutes before a
  consumer reads it, and livepeer-builder-core marks a rate stale after 600s.
  Use `--refresh-interval 30s` here and `RefreshInterval = "30s"` in node.

## Run

The module requires the Go toolchain livepeer/node declares at the pin below
(Go 1.27.4). `GOTOOLCHAIN=auto` downloads it.

```sh
go test ./...
go build -o livepeer-onchain-discovery ./cmd/livepeer-onchain-discovery

export LIVEPEER_ONCHAIN_DISCOVERY_RPC_URL='https://arb-mainnet.example/rpc'
./livepeer-onchain-discovery
```

The RPC URL usually carries a provider key. It is not written to the log, to
`/readyz`, or to `--help`. `--rpc-url-file` keeps it out of the environment.

The `Dockerfile` builds a static binary on `scratch` that runs as uid 65532.
The image has the CA bundle and nothing else, so no shell or `curl` for a
health check; check `/readyz` from outside.

```sh
docker build -t livepeer-onchain-discovery .
docker run --rm -p 127.0.0.1:8939:8939 -v "$PWD/rpc-url:/run/secrets/rpc-url:ro" \
  livepeer-onchain-discovery --listen 0.0.0.0:8939 --rpc-url-file /run/secrets/rpc-url \
  --addendum https://controlcenter-api.livepeer.live
```

CI runs `go mod tidy -diff`, `go vet ./...` and `go test -race ./...` on every
pull request and every push to `main`. The schema tests serve real inventories
through the service and validate `/discovery` against `docs/discovery.schema.json`
from the pinned livepeer/node module, with `santhosh-tekuri/jsonschema/v6` v6.0.3
and formats asserted, as node's own `discovery/schema_test.go` does.

`GET /healthz`, `GET /readyz`, and `GET /discovery` share `127.0.0.1:8939`,
which is the port the current stacks health-check.

## livepeer/node pin

`go.mod` pins livepeer/node at `v1.0.11`
(`cafa3cee13d98e183ffeae27e10c2f31a75547cf`). That release raises the response
limit to 3 MiB, adds an entry's optional `orchestrator` and a runner's optional
`openapi_url`, and polls a discovery URL with a query as written.
`/discovery` serves that release's `docs/discovery.schema.json` contract, and the tests validate it against the
schema file in that module. The pin moves together with livepeer-builder-core's
`docs/references/upstream-baseline.md`, which watches node for schema changes;
this repository has no watcher of its own.

## Who is eligible

On each directory load the process looks up `BondingManager` in the Controller
(`0xD8E8328501E9645d16Cf49539efC04f734606ee4`) and walks
`getFirstTranscoderInPool` / `getNextTranscoderInPool`. The walk stops at the
reported pool size, at 1000, and at a repeated address.

An orchestrator is kept when `isActiveTranscoder` is true and `getServiceURI`
is a base URL node's `ValidateURL` accepts. The default registry is the AI Service
Registry `0x04C0b249740175999E5BF5c9ac1dA92431EF34C5`. The Controller does not
register that contract, so this is an override of the protocol
`ServiceRegistry`. `--service-registry controller` reads the protocol registry
instead. Any other address is used as that registry, with the service-registry
ABI.

These registrations are not kept:

- an inactive orchestrator, or an empty URI
- a URI that is not absolute `http` or `https`, or that has user info, a query,
  or a fragment, logged as `discovery.service_uri_invalid`

Any other URI is a source. One that does not answer `/discovery`, such as a
network-modules manifest, is evicted by node's collector like any failing source.

One orchestrator whose own call reverts is skipped. A failure of the RPC
itself (HTTP 429 or 5xx, JSON-RPC `-32005` or `-32603`, or a transport
failure) is retried after 0.5s and 2s, then the load fails and the previous
directory is kept. A failed first load is retried after 30s, doubling up to the
directory interval, and nothing is published until a load succeeds. A malformed
chain result fails the load rather than being read as "not registered".

Each registered source is probed at `<base>/discovery`. There is no
orchestrator file; addendum services are the only sources not read from the
chain. A source that is itself a discovery service, in
front of several orchestrators, is served as it answers: its entries name the
orchestrators that own the runners.

## HTTP

`GET /discovery` is livepeer/node's inventory, built as node's discovery builds
it: each entry under the `address` its source wrote, and node's merge when two
sources list the same runner. An entry's `orchestrator` is served when its source
sent a valid one. A `nodes` metadata entry lists each source that has answered,
chain or addendum, and when it was last queried. Runner objects are the JSON the
source sent. There is no app filter.

The body must stay under node's 3 MiB limit. A larger one is still served, with
a warning in the log, but livepeer/node consumers (the signer and
`livepeer-discovery`) reject the whole body, chain runners included
([livepeer/node#113](https://github.com/livepeer/node/issues/113)). On
2026-12-09 the chain (49 registered, 2 answering) plus the
`controlcenter-api.livepeer.live` addendum came to 1.52 MB, 34 addresses and
4180 runners; the addendum is about 1.49 MB of it.

Until the first directory load and the first complete probe round have finished,
`/discovery` answers 503, not an empty inventory. A consumer, livepeer/node's
`livepeer-discovery` or an engine, keeps what it had after a non-200, while `[]`
would tell it the chain has no runners. From then on it answers 200, including a
genuine `[]`.

`GET /healthz` is 200 while the process is serving.

`GET /readyz` is 503 until a directory load has succeeded and one complete probe
round over every source has finished, then 200 while the refresh loops are
running. There is no quorum: `orchestrators` is how many sources are registered
on chain, and `serving` how many sources answered, addendum services included,
for alerting. `directory_error`
is a stable reason this process wrote (`rpc_http_429`, `rpc_error_-32000`,
`rpc_request_failed`, `malformed_result`, `contract_unresolved`), or null. It
is not the provider's error text.

Probing, TLS, the 3 MiB limit, eviction, and duplicate-runner merge are the
node collector's: 5 at a time, a 3s timeout, no redirects, and the system's
trust store. Private addresses are refused unless granted. The cache is memory
only and is dropped on exit.

## What a source may advertise

Whatever node's discovery would publish from it. There is no allowlist, no
check that an entry's `address` is the source's own, and no rule on a runner's
`metadata`: the chain's admission bar above is the only one. An addendum service
is trusted as the operator chose it, below the chain: it speaks only for
addresses no chain source published.

## Settings

Flags override the environment when the flag is present. Names use the prefix
`LIVEPEER_ONCHAIN_DISCOVERY_`.

| Flag | Environment suffix | Default |
| --- | --- | --- |
| `--rpc-url` | `RPC_URL` | unset. Required for the chain directory, unless `--rpc-url-file` names it |
| `--rpc-url-file` | `RPC_URL_FILE` | unset. A file holding the RPC URL, read when `--rpc-url` is unset, as node's `RPCURLFile` is |
| `--controller` | `CONTROLLER` | `0xD8E8328501E9645d16Cf49539efC04f734606ee4` |
| `--service-registry` | `SERVICE_REGISTRY` | the AI Service Registry. `controller` reads the protocol registry |
| `--directory-interval` | `DIRECTORY_INTERVAL` | `1h` |
| `--refresh-interval` | `REFRESH_INTERVAL` | `5m` |
| `--max-failed-refreshes` | `MAX_FAILED_REFRESHES` | `6`. `0` evicts on the first failed probe |
| `--listen` | `LISTEN` | `127.0.0.1:8939` |
| `--addendum` | `ADDENDUM` | unset. Comma-separated discovery services polled beside the chain. A base URL is polled at `/discovery`, as node's `Nodes` are; a URL with a query is polled as written |
| `--grants` | `GRANTS` | unset. Comma-separated IP, IP:port, or CIDR for private sources. Leave unset in production: anyone registered on chain chooses their own URI |

## Known limit

The collector drops a runner with no `observed_at`, or one more than 30 seconds
in the future. Orchestrators on livepeer/node v1.0.2 do not stamp `observed_at`,
so their runners do not appear until they run v1.0.4 or later; they then appear
with no change here. That is the same limit as node's `livepeer-discovery`.

## Decisions

- One process, and livepeer/node's `GET /discovery` contract. A consumer
  cannot tell this service from node's discovery.
- The node's collector does the probing. This repository decides the source
  list from the chain and serves the collector's cache. `discovery.Server`
  keeps its list unexported, so the list is applied with `Collector.SetSources`.
  A static `Nodes` list stays in livepeer/node's TOML config, and node's
  discovery combines sources.
- No trust rules of its own over chain sources (issue #3). An earlier rule that
  each source speak only for its own address dropped every runner behind an
  aggregated service URI, and node's discovery has no such rule.
- The addendum has one rule: the chain wins an address. Aggregators such as
  `controlcenter-api.livepeer.live` list orchestrators whose own `/discovery`
  does not answer, so they are polled here rather than behind a second
  discovery process. Node's merge already serves each address once; the rule
  keeps an aggregator's entry for that address out, so what an answering chain
  orchestrator says about itself is what is served. A runner URL an aggregator
  lists under another address is still node's merge: the newer stamp wins.
- The AI Service Registry is the default because that is where AI orchestrators
  register, and the Controller does not know that contract.
- Health and discovery share one listener so a check of port 8939 sees
  readiness. The node's own discovery puts `/readyz` on a second port.
