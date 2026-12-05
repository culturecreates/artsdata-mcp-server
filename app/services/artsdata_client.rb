require "net/http"
require "uri"
require "json"

class ArtsdataClient

  ARTSDATA_BASE_URL = 'http://kg.artsdata.ca/resource/'.freeze
  ARTSDATA_ONTOLOGY_BASE_URL = 'http://kg.artsdata.ca/ontology/'.freeze

  SKOS_BASE_URL = 'http://www.w3.org/2004/02/skos/core#'.freeze

  RDF_TYPE_PROPERTY_ID = 'http://www.w3.org/1999/02/22-rdf-syntax-ns#type'.freeze
  IN_SCHEME_PROPERTY_ID = "#{SKOS_BASE_URL}inScheme".freeze
  START_DATE_PROPERTY_ID = 'http://schema.org/startDate'.freeze
  LOCATION_PROPERTY_ID = 'schema:location'.freeze

  ORGANIZER_OR_PERFORMER_PROPERTY_ID = 'schema:organizer|schema:performer'.freeze
  HAS_EVENT_TYPE_CONCEPT_PROPERTY_ID = 'http://kg.artsdata.ca/ontology/hasEventTypeConcept'.freeze

  EVENT_TYPE_URI = "#{ARTSDATA_ONTOLOGY_BASE_URL}Event".freeze

  SOURCES_TIMEOUT_SECONDS = 5
  SAFE_ENTITY_URI = %r{\Ahttps?://[^\s<>"{}|\\^`]+\z}

  MATCH_QUANTIFIER_ANY = 'any'.freeze
  NO_FILTER_MESSAGE = 'Provide at least one filter: a date range, place, artist, organization or event type concept.'.freeze
  MATCH_QUALIFIER_DATE_RANGE_URI = "http://kg.artsdata.ca/resource/reconciliation-qualifier-date-range"

  attr_reader :reconciliation_endpoint

  def initialize(
    reconciliation_endpoint: ENV.fetch("ARTSDATA_RECONCILIATION_ENDPOINT")
  )
    @reconciliation_endpoint = reconciliation_endpoint
  end

 def search_items(query:, types:, lang:, limit:, in_scheme:)

    type_uris = Array(types).compact
    scheme_uris = Array(in_scheme).compact
    query_type = type_uris.first if type_uris.one?

    conditions = [{ matchType: "name", propertyValue: query, required: true }]
    conditions << add_condition(RDF_TYPE_PROPERTY_ID, type_uris, MATCH_QUANTIFIER_ANY) if type_uris.size > 1
    conditions << add_condition(IN_SCHEME_PROPERTY_ID, scheme_uris, nil) if scheme_uris.any?

    payload = {
      queries: [
        {
          limit: limit,
          type: query_type,
          conditions: conditions
        }.compact
      ]
    }

    body = execute_reconciliation_query(payload, lang: lang, route: 'match')
    format_search_results(body.fetch("results", []))
  end

  # `lang` is the requested language. Each language-tagged property keeps only the literals in that language;
  # failing those, its untagged literals; failing those, the literals of one other language, marked as fallbacks.
  def format_get_entity_results(input_data, lang: nil)
    parse_loc_str = lambda do |vals|
      if lang
        vals = vals.select { |v| v["lang"] == lang }.presence ||
               vals.reject { |v| v["lang"] }.presence ||
               vals.select { |v| v["lang"] == vals.first["lang"] }
      end
      vals.map do |v|
        { "value" => v["str"] || "" }.tap do |h|
          next unless v["lang"]

          h["language"] = v["lang"]
          h["fallback"] = true if lang && v["lang"] != lang
        end
      end
    end
    extract_val   = ->(vals) { vals.filter_map { |v| v["str"] || v["id"] } }
    # The extend service trims the Artsdata namespace from hasEventTypeConcept values
    # (e.g. "MusicPerformance"); the MCP server returns them as full concept URIs.
    to_concept_uris = lambda do |vals|
      extract_val.call(vals).reject(&:blank?).map { |id| id.start_with?("http") ? id : "#{ARTSDATA_BASE_URL}#{id}" }
    end

    ref_name      = lambda do |value|
      name_prop = (value["properties"] || []).find { |p| p["id"] == "name" }
      next nil unless name_prop
      name_prop.fetch("values", []).filter_map { |v| v["str"] }.find(&:present?)
    end

    to_entity_refs = lambda do |values|
      values.filter_map do |value|
        raw_id = value["id"] || value["str"]
        next nil if raw_id.blank?

        uri = raw_id.start_with?("http") ? raw_id : "#{ARTSDATA_BASE_URL}#{raw_id}"
        ref = { "id" => uri.split("/").last, "uri" => uri }
        name = ref_name.call(value)
        ref["name"] = name if name
        ref
      end
    end

    loc_str_fields = {
      "alternate_names" => %w[alternateName],
      "description" => %w[description],
      "disambiguatingDescription" => %w[disambiguatingDescription]
    }
    single_str_fields = {
      "main_entity_of_page" => %w[url mainEntityOfPage],
      "start_date"           => %w[startDate],
      "end_date"             => %w[endDate],
    }
    single_id_fields = {
      "event_status"         => %w[eventStatus],
      "event_attendance_mode" => %w[eventAttendanceMode],
    }
    value_list_fields = {
      "same_as"         => %w[sameAs],
    }
    entity_ref_fields = %w[performer organizer location]

    known_keys = %w[name type] + loc_str_fields.values.flatten +
                 single_str_fields.values.flatten + single_id_fields.values.flatten +
                 value_list_fields.values.flatten + %w[hasEventTypeConcept] + entity_ref_fields

    input_data.compact.map do |entity|
      props = (entity["properties"] || []).group_by { |p| p["id"] }
      values_for = ->(ids) { ids.map { |id| props[id] }.compact.first&.first&.fetch("values", nil) }

      # Parse and construct the required `types` array
      type_vals = values_for.call(["type"])
      parsed_types = if type_vals
                       type_vals.filter_map do |v|
                         uri = v["id"] || v["str"]
                         next unless uri
                         label = uri.split("/").last || uri
                         { "uri" => uri, "label" => label }
                       end
                     else
                       []
                     end

      # Fallback to default Event type if list is empty
      if parsed_types.empty?
        parsed_types = [{ "uri" => "http://kg.artsdata.ca/ontology/Event", "label" => "Event" }]
      end

      result = {
        "id"    => entity["id"],
        "uri"   => "#{ARTSDATA_BASE_URL}#{entity["id"]}",
        "types" => parsed_types,
        "name"  => props["name"] ? parse_loc_str.call(props["name"].first["values"]) : []
      }

      loc_str_fields.each do |key, ids|
        vals = values_for.call(ids)
        result[key] = parse_loc_str.call(vals) if vals
      end

      single_str_fields.each do |key, ids|
        val = values_for.call(ids)&.dig(0, "str")
        result[key] = val if val
      end

      single_id_fields.each do |key, ids|
        val = values_for.call(ids)&.dig(0, "id")
        result[key] = val if val
      end

      value_list_fields.each do |key, ids|
        vals = values_for.call(ids)
        result[key] = extract_val.call(vals) if vals
      end

      concept_vals = values_for.call(%w[hasEventTypeConcept])
      result["has_event_type_concept"] = to_concept_uris.call(concept_vals) if concept_vals

      entity_ref_fields.each do |key|
        vals = values_for.call([key])
        result[key] = to_entity_refs.call(vals) if vals
      end

      extra_props = props.except(*known_keys).map do |prop_id, items|
        {
          "predicate" => { "uri" => "http://schema.org/#{prop_id}", "label" => prop_id },
          "values"    => items.flat_map { |item| extract_val.call(item["values"]) }
        }
      end
      result["additional_properties"] = extra_props unless extra_props.empty?

      result
    end
  end

  # With `lang`, language-tagged properties are narrowed to that language (see format_get_entity_results);
  # without it, every literal the extend service returns is kept, as search_events expects.
  def get_entity_by_extend_service(ids:, lang: nil)

    payload = {
      "ids": ids,
      "properties": [
        { "id": "name" },
        { "id": "http://www.w3.org/1999/02/22-rdf-syntax-ns#type" },
        { "id": "startDate" },
        { "id": "endDate" },
        { "id": "disambiguatingDescription" },
        { "id": "description" },
        { "id": "http://kg.artsdata.ca/ontology/hasEventTypeConcept" },
        { "id": "url" },
        { "id": "sameAs" },
        { "id": "eventStatus" },
        { "id": "eventAttendanceMode" },
        { "id": "location", "settings": { "content": "expand" } },
        { "id": "offers" },
        { "id": "performer", "settings": { "content": "expand" } },
        { "id": "organizer", "settings": { "content": "expand" } }
      ]
    }

    body = execute_reconciliation_query(payload, lang: lang || "en", route: 'extend')
    rows = body.fetch("rows", [])

    # The extend service sporadically returns null for some ids. Ask once more for just those.
    missing_ids = ids.zip(rows).filter_map { |id, row| id if row.nil? }
    if missing_ids.any?
      retried = execute_reconciliation_query(payload.merge("ids": missing_ids), lang: lang || "en", route: 'extend').fetch("rows", [])
      rows = rows.compact + retried
    end

    format_get_entity_results(rows, lang: lang)
  end


  def search_events(startDateFrom:, startDateTo:, places:, artists:, organizations:,
                    has_event_type_concept:, language:, limit:)

    uri_filters = [
      [LOCATION_PROPERTY_ID, places, MATCH_QUANTIFIER_ANY],
      [ORGANIZER_OR_PERFORMER_PROPERTY_ID, Array(artists).compact | Array(organizations).compact,
       MATCH_QUANTIFIER_ANY],
      [HAS_EVENT_TYPE_CONCEPT_PROPERTY_ID, has_event_type_concept, nil]
    ]

    conditions = [date_range_condition(startDateFrom, startDateTo)]
    conditions += uri_filters.filter_map do |property_id, values, match_quantifier|
      uris = Array(values).compact
      add_condition(property_id, uris, match_quantifier) if uris.any?
    end
    conditions.compact!
    raise ArgumentError, NO_FILTER_MESSAGE if conditions.empty?

    payload = {
      queries: [
        {
          limit: limit,
          type: EVENT_TYPE_URI,
          conditions: conditions
        }.compact
      ]
    }

    data = execute_reconciliation_query(payload, lang: language, route: 'match')

    ids = Array(data["results"]).flat_map do |result|
      result["candidates"].presence&.map { |c| c["id"] }
    end.compact

    ids.empty? ? [] : get_entity_by_extend_service(ids:)
  end

  # The datasets an entity was built from, through the source records that are schema:sameAs the
  # entity. A dataset with a schema:maintainer (its website) is returned as {uri, url}, otherwise as
  # {uri, name}. Best effort: any SPARQL failure yields [] so it never breaks the caller.
  def entity_sources(uri)
    return [] unless uri.to_s.match?(SAFE_ENTITY_URI)

    query = "SELECT ?dataset ?name ?maintainer WHERE { <#{uri}> ^<http://schema.org/sameAs>/<http://rdfs.org/ns/void#inDataset> ?dataset . " \
            "OPTIONAL { ?dataset <http://schema.org/name> ?name } OPTIONAL { ?dataset <http://schema.org/maintainer> ?maintainer } } LIMIT 50"
    rows = SparqlClient.new(timeout: SOURCES_TIMEOUT_SECONDS).query(query).dig("results", "bindings") || []

    rows.group_by { |row| row.dig("dataset", "value") }.map do |dataset, dataset_rows|
      maintainer = dataset_rows.filter_map { |row| row.dig("maintainer", "value").presence }.first
      name = dataset_rows.filter_map { |row| row.dig("name", "value").presence }.first
      maintainer ? { "uri" => dataset, "url" => maintainer_url(maintainer) } : { "uri" => dataset, "name" => name }.compact
    end
  rescue SparqlClient::Error => e
    Rails.logger.error("ArtsdataClient#entity_sources failed for #{uri}: #{e.message}")
    []
  end

  private

  # A maintainer is the source's website, sometimes written as a bare domain: always return a URL.
  def maintainer_url(maintainer)
    value = maintainer.strip
    value.match?(%r{\Ahttps?://}i) ? value : "https://#{value}"
  end

  def date_range_condition(start_date_from, start_date_to)
    return nil if start_date_from.blank? && start_date_to.blank?

    add_condition(START_DATE_PROPERTY_ID, "#{start_date_from}/#{start_date_to}", nil,
                  MATCH_QUALIFIER_DATE_RANGE_URI)
  end

  def add_condition(property_id, property_value, match_quantifier, match_qualifier = nil)
    {
      matchType: "property",
      propertyId: property_id,
      propertyValue: property_value,
      required: true,
      matchQuantifier: match_quantifier,
      matchQualifier: match_qualifier
    }.compact
  end

  def execute_reconciliation_query(payload, lang: "en", route:)
    uri = URI.join(reconciliation_endpoint, route)
    request = Net::HTTP::Post.new(uri)
    request["Content-Type"] = "application/json"
    request["accept-language"] = lang
    request.body = JSON.generate(payload)

    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https") do |http|
      http.request(request)
    end

    return {} unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body)
  rescue StandardError => e
    Rails.logger.error("ArtsdataClient#execute_reconciliation_query failed (route: #{route}): #{e.class}: #{e.message}")
    {}
  end

  def format_search_results(rows)
    candidates = rows.flat_map { |row| row.fetch("candidates", []) }

    candidates.map do |candidate|
      # Build the full URI using the candidate's id
      uri = "http://kg.artsdata.ca/resource/#{candidate['id']}"

      # Merge/override the computed URI and strip out unwanted keys
      candidate.merge("uri" => uri, "label" => "[#{candidate['name']} (#{candidate['id']})](#{uri.sub('http:', 'https:')})").except("score", "match", "features")
    end
  end

end
