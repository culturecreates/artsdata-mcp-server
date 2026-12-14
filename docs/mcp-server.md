# Artsdata MCP Server

The Artsdata MCP Server exposes the [Artsdata](https://artsdata.ca) knowledge
graph to AI agents and LLM-based tools via the
[Model Context Protocol](https://modelcontextprotocol.io) (MCP). It lets an
agent search for entities (organizations, people, places), fetch full entity
details, and search for events — all backed by Artsdata's linked-data
knowledge graph.

## Endpoint

```text
https://mcp.artsdata.ca/mcp
```

The server implements the MCP **Streamable HTTP** transport in **stateless**
mode. Requests are JSON-RPC 2.0 messages sent via `POST`. The protocol still
requires the client to send `initialize` before any other request, but the
server does not persist a session afterward — no `Mcp-Session-Id` is issued,
and none is expected on later requests. Each request (including `initialize`
itself) is handled independently, since none of the tools depend on
per-connection state.

| | |
|---|---|
| Transport | Streamable HTTP (JSON-RPC 2.0 over `POST`) |
| Protocol version | Negotiated per client via the `initialize` handshake. Any of `2024-11-05`, `2025-03-26`, `2025-06-18`, `2025-11-25` is accepted and echoed back as-is; an unrecognized version (including the modern `2026-07-28`, which is only reachable via per-request `_meta`, not the handshake) falls back to the latest handshake version, `2025-11-25`. |
| Auth | None (public) |

## Connecting a client

Most MCP-aware tools (Claude Code, Claude Desktop, etc.) can connect directly
by pointing an MCP client configuration at the endpoint above — no manual
handshake required. For a custom/manual client, the flow is:

### 1. Send the `initialize` handshake

```bash
curl -i -X POST https://mcp.artsdata.ca/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{
    "jsonrpc": "2.0",
    "id": 1,
    "method": "initialize",
    "params": {
      "protocolVersion": "2025-06-18",
      "capabilities": {},
      "clientInfo": { "name": "my-client", "version": "1.0" }
    }
  }'
```

The response does **not** include an `Mcp-Session-Id` header — the server is
stateless, so there is no session to track and none to send back on later
requests.

### 2. Send the `initialized` notification

```bash
curl -X POST https://mcp.artsdata.ca/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'
```

### 3. List available tools

```bash
curl -X POST https://mcp.artsdata.ca/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
```

### 4. Call a tool

```bash
curl -X POST https://mcp.artsdata.ca/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{
    "jsonrpc": "2.0",
    "id": 3,
    "method": "tools/call",
    "params": {
      "name": "get_entity",
      "arguments": { "uri": "http://kg.artsdata.ca/resource/K11-70" }
    }
  }'
```

## Tools

### `search_entities`

Search for entities in the Artsdata knowledge graph by name and, optionally,
type.

**Input**

| Parameter | Type | Required | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
|---|---|---|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `query` | string | Yes | Non-empty search query.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| `types` | array of type URIs | No | Filter results by entity type. One or more of `http://kg.artsdata.ca/ontology/Event`, `http://kg.artsdata.ca/ontology/Place`, `http://kg.artsdata.ca/ontology/Person`, `http://kg.artsdata.ca/ontology/Organization`, `http://dbpedia.org/ontology/Agent`, `http://www.w3.org/2004/02/skos/core#Concept`.                                                                                                                                                                                                                                                                                         |
| `in_scheme` | array of URIs | No | `skos:ConceptScheme` URIs; results are restricted to concepts declared `skos:inScheme` one of them. The Artsdata vocabularies is `http://kg.artsdata.ca/resource/ArtsdataEventTypes`; the graph also holds vocabularies from other publishers, whose concepts the `search_events` filters do not accept. Normally combined with `types: ["http://www.w3.org/2004/02/skos/core#Concept"]`, to find the concept URI behind a label before calling `search_events` with `has_event_type_concept`. |
| `language` | `en` \| `fr` | No (default `en`) | Language for matching/labels.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| `limit` | integer (1–50) | No (default 25) | Max number of results.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        |

**Output**

```json
{
  "results": [
    {
      "id": "string",
      "name": "string",
      "description": "string",
      "type": [ { "id": "uri", "name": "string" } ],
      "uri": "uri"
    }
  ]
}
```

**Example call**

```json
{
  "name": "search_entities",
  "arguments": {
    "query": "Cirque du Soleil",
    "types": ["Organization"],
    "limit": 5
  }
}
```

### `get_entity`

Retrieve full details for a single entity, given its Artsdata URI.

**Input**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `uri` | string (URI) | Yes | The Artsdata entity URI. |

**Output**

```json
{
  "id": "string",
  "uri": "uri",
  "types": [ { "uri": "uri", "label": "string" } ],
  "name": [ { "value": "string", "language": "en|fr" } ],
  "alternate_names": [ { "value": "string", "language": "en|fr" } ],
  "description": [ { "value": "string", "language": "en|fr" } ],
  "main_entity_of_page": "uri",
  "same_as": ["string"],
  "additional_properties": [
    {
      "predicate": { "uri": "uri", "label": "string" },
      "values": ["string"]
    }
  ]
}
```

**Example call**

```json
{
  "name": "get_entity",
  "arguments": {
    "uri": "https://kg.artsdata.ca/resource/K11-70"
  }
}
```

**Example response**

```json
{
  "id": "K11-70",
  "uri": "http://kg.artsdata.ca/resource/K11-70",
  "name": [
    { "value": "Klondike Institute of Art & Culture", "language": "en" },
    { "value": "Klondike Institute of Art & Culture" },
    { "value": "Klondike Institute of Art & Culture", "language": "fr" }
  ]
}
```

### `search_events`

Search for events in the Artsdata knowledge graph by place, artist, organization, event type concept, and 
language. The reconciliation query is always typed `ado:Event`; event types are filtered on `ado:hasEventTypeConcept`.

**Input**

| Parameter | Type | Required | Description                                                                                                                                                                                                                                                                                                                                                                                                  |
|---|---|---|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `startDateFrom` | string (ISO 8601) | No | Lower bound filter; includes events starting on or after this date/time.                                                                                                                                                                                                                                                                                                                                     |
| `startDateTo` | string (ISO 8601) | No | Upper bound filter; includes events starting on or before this date/time.                                                                                                                                                                                                                                                                                                                                    |
| `places` | array of URIs | No | Artsdata URIs of specific venues (a theatre, hall, room or stage), e.g. `http://kg.artsdata.ca/resource/K5-69`. Matched on `schema:location`; a venue URI also covers the venues contained within it. Resolve a name with `search_entities` (`types: ["Place"]`). Not for cities, provinces or countries — those are not in the place hierarchy and return nothing.                                          |
| `artists` | array of URIs | No | Artsdata URIs of people, e.g. `http://kg.artsdata.ca/resource/K2-6574`. Resolve a name with `search_entities` (`types: ["Person"]`).                                                                                                                                                                                                                                                                         |
| `organizations` | array of URIs | No | Artsdata URIs of organizations, e.g. `http://kg.artsdata.ca/resource/K5-72`. Matched together with `artists` on `schema:organizer\|schema:performer`.                                                                                                                                                                                                                                                        |
| `has_event_type_concept` | array of URIs | No | Matched on `ado:hasEventTypeConcept`. Each value must be a concept of the Artsdata Event Types vocabulary, `adr:ArtsdataEventTypes` (`http://kg.artsdata.ca/resource/ArtsdataEventTypes`), e.g. `http://kg.artsdata.ca/resource/ClassicalMusicPerformance`. A schema.org class such as `http://schema.org/MusicEvent`, a bare label, or a concept from another publisher's vocabulary in the graph returns nothing rather than an error. Resolve a label with `search_entities` (`types: ["…skos/core#Concept"]`, `in_scheme: ["…/ArtsdataEventTypes"]`), or list the vocabulary with `sparql_query`: `?concept skos:inScheme <http://kg.artsdata.ca/resource/ArtsdataEventTypes> ; skos:prefLabel ?label`. |
| `language` | string | No (default `en`) | Language of the labels in the response. It does not filter events by the language they are performed in.                                                                                                                                                                                                                                                                                                     |
| `limit` | integer (1–50) | No (default 25) | Max number of results.                                                                                                                                                                                                                                                                                                                                                                                       |

**Output**

Each matching event is returned in the same detailed shape as `get_entity`
(the tool internally resolves matches to full entity records):

```json
{
  "results": [
    {
      "id": "string",
      "uri": "uri",
      "types": [ { "uri": "uri", "label": "string" } ],
      "name": [ { "value": "string", "language": "en|fr" } ],
      "description": [ { "value": "string", "language": "en|fr" } ],
      "main_entity_of_page": "uri",
      "additional_properties": [
        {
          "predicate": { "uri": "uri", "label": "string" },
          "values": ["string"]
        }
      ]
    }
  ]
}
```

Labels are no longer accepted for `places`, `artists` or `organizations`: pass
URIs, resolving names with `search_entities` first.

**Example call**

```json
{
  "name": "search_events",
  "arguments": {
    "organizations": ["http://kg.artsdata.ca/resource/K5-72"],
    "has_event_type_concept": ["http://kg.artsdata.ca/resource/ClassicalMusicPerformance"],
    "startDateFrom": "2026-09-01",
    "limit": 10
  }
}
```

### `get_schema`

Returns the Artsdata data model so an agent can write SPARQL against
`https://query.artsdata.ca/query` without prior knowledge of Artsdata's
ontology. It is compiled from
[`artsdata-schema.ttl`](https://docs.artsdata.ca/artsdata-schema.ttl) (the
Artsdata Ontology plus the CORE graph SHACL shapes) into a class-centric
digest. All shapes that apply to a class (core, ontology-extension,
equivalent-class, superclass and value shapes) are merged into one property
list. IRIs are written as CURIEs over the returned `prefixes`, and paths as
SPARQL property paths. Validation-only details (`sh:message`, `sh:sparql`)
are dropped.

The file is fetched at runtime and cached in process (24h by default). If a
refresh can't fetch or parse it, the last good digest is kept; if nothing has
been loaded yet, the tool call fails.

**Input:** none (`{}`).

**Output (abridged)**

```json
{
  "about": { "title": "Artsdata Ontology", "version": "1.4.0", "source": "https://docs.artsdata.ca/artsdata-schema.ttl", "sparql_endpoint": "https://query.artsdata.ca/query" },
  "conventions": ["Use the `prefixes` verbatim in SPARQL. schema: is http://schema.org/ (http, not https).", "..."],
  "prefixes": { "ado": "http://kg.artsdata.ca/ontology/", "adr": "http://kg.artsdata.ca/resource/", "schema": "http://schema.org/", "...": "..." },
  "classes": [
    {
      "class": "schema:Event",
      "label": "Event",
      "equivalent_classes": ["ado:Event"],
      "shapes": ["ads:AdoEventShape", "ads:CoreEventShape"],
      "properties": [
        { "path": "schema:location", "label": "location", "required": true, "node_kind": "IRI", "classes": ["schema:Place"], "pattern": "^http://kg\\.artsdata\\.ca/resource/" },
        { "path": "schema:name", "label": "name", "required": true, "datatypes": ["rdf:langString", "xsd:string"], "unique_lang": true },
        { "path": "schema:eventStatus", "label": "event status", "required": false, "max_count": 1, "in": ["schema:EventPostponed", "schema:EventScheduled", "..."] },
        {
          "path": "ado:hasEventTypeConcept", "label": "has event type", "required": false, "node_kind": "IRI", "classes": ["skos:Concept"],
          "sub_property_of": ["schema:additionalType"],
          "value_shape": { "label": "Artsdata Event Type Concept", "properties": [ { "path": "skos:inScheme", "required": false, "has_value": ["adr:ArtsdataEventTypes"] } ] }
        }
      ]
    }
  ],
  "vocabularies": [
    { "property": "ado:hasEventTypeConcept", "scheme": "adr:ArtsdataEventTypes", "label": "Artsdata Event Type Concept", "classes": ["skos:Concept"] }
  ]
}
```

### `sparql_query`

Runs a read-only SPARQL 1.1 query against `https://query.artsdata.ca/query`
and returns the endpoint's
[SPARQL 1.1 Query Results JSON](https://www.w3.org/TR/sparql11-results-json/)
as is. It is a thin pass-through: the agent writes the query from what
`get_schema` returns, and the server neither builds nor rewrites it.

The intended flow is `get_schema` (learn the model) → `sparql_query` (run the
query) → `get_entity` / `search_entities` for details about the entities in
the results.

Guard rails:

- Only `SELECT` and `ASK` are accepted (the forms whose result is SPARQL
  Results JSON). Updates, `CONSTRUCT` and `DESCRIBE` are refused before
  anything is sent to the endpoint.
- At most 1000 rows are returned. When the endpoint returns more, the rest is
  cut and `truncated: true` is added; agents should use `LIMIT` / `OFFSET`.
- When the endpoint rejects a query (HTTP 400, e.g. a syntax error), the tool
  returns `isError: true` with the endpoint's message so the agent can fix the
  query and retry. Timeouts and endpoint failures are returned the same way.

**Input**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `query` | string | Yes | A complete SPARQL `SELECT` or `ASK` query, with a `PREFIX` for every prefix it uses. |

**Example call**

```json
{
  "name": "sparql_query",
  "arguments": {
    "query": "PREFIX schema: <http://schema.org/>\nPREFIX ado: <http://kg.artsdata.ca/ontology/>\nSELECT ?event ?name WHERE { ?event a ado:Event ; schema:name ?name . FILTER(LANG(?name) = \"en\") } LIMIT 2"
  }
}
```

**Example response**

```json
{
  "head": { "vars": ["event", "name"] },
  "results": {
    "bindings": [
      {
        "event": { "type": "uri", "value": "http://kg.artsdata.ca/resource/K11-1" },
        "name": { "type": "literal", "value": "Concert", "xml:lang": "en" }
      }
    ]
  }
}
```

An `ASK` query returns `{ "head": {}, "boolean": true }`.

### Auditing property changes

Use `sparql_query` to answer questions such as "which event properties changed
in the last 24 hours?". CORE contains current assertions; the historical
RDF-star annotations are in `http://kg.artsdata.ca/logs`. Do not require
the annotated triple to still exist in CORE: that would miss deletions.

First identify recently modified events using their metadata resources:

```sparql
PREFIX schema: <http://schema.org/>
PREFIX xsd: <http://www.w3.org/2001/XMLSchema#>
SELECT DISTINCT ?event ?name ?modified WHERE {
  GRAPH <http://kg.artsdata.ca/core> {
    ?metadata schema:about ?event ; schema:dateModified ?modified .
    FILTER(?modified >= NOW() - "P1D"^^xsd:dayTimeDuration)
    ?event a schema:Event ; schema:name ?name .
  }
}
ORDER BY DESC(?modified)
LIMIT 100
```

For each event (or a bounded batch using VALUES), query the logs graph for
generated and invalidated assertions. Refresh activity IRIs follow the
observed convention `{event URI}_refresh_{timestamp}`. For example:

```sparql
PREFIX prov: <http://www.w3.org/ns/prov#>
SELECT ?property ?value ?operation WHERE {
  GRAPH <http://kg.artsdata.ca/logs> {
    << <http://kg.artsdata.ca/resource/K23-12290>
       ?property ?value >> ?operation
       <http://kg.artsdata.ca/resource/K23-12290_refresh_2026-12-13T15:59:10+00:00> .
    VALUES ?operation { prov:wasGeneratedBy prov:wasInvalidatedBy }
  }
}
LIMIT 100
```

To discover activities rather than assume the exact timestamp, use the
following pattern with a known event URI:

```sparql
PREFIX prov: <http://www.w3.org/ns/prov#>
SELECT ?property ?value ?operation ?activity WHERE {
  GRAPH <http://kg.artsdata.ca/logs> {
    << <http://kg.artsdata.ca/resource/K23-12290>
       ?property ?value >> ?operation ?activity .
    VALUES ?operation { prov:wasGeneratedBy prov:wasInvalidatedBy }
  }
}
LIMIT 100
```

Filter the returned refresh activity timestamps to the requested interval
(including timezone offsets); do not assume every historical annotation is
recent. For large result sets use bounded batches and pagination. Avoid
unrestricted named-graph scans, which may time out.

Interpret `prov:wasGeneratedBy` as an added assertion and
`prov:wasInvalidatedBy` as a removed assertion. Group by event, activity and
predicate to identify replacements (both operations), additions and
deletions. Current CORE annotations alone are not a complete change history.
Blank-node values (e.g. images) may require inspecting nested assertions
before concluding that the underlying image URL changed.

**Verified example (2026-12-13):** K23-12290 had one invalidated
`schema:superEvent` assertion pointing to
`http://kg.footlight.io/resource/co-motion-ca_simon-gouache-pour-linstant`
and no generated assertion in that refresh. A bounded audit of 28 recently
modified events returned this deletion and 27 generated `schema:image`
assertions. This is an illustrative historical result, not a permanent
fixture or a guarantee of current data.

## See also

- [Model Context Protocol specification](https://modelcontextprotocol.io)
- [Artsdata](https://artsdata.ca)
