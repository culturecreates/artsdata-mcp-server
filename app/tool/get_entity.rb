require "mcp"
require "json"

class GetEntity < MCP::Tool

  LANGUAGE_NOTE = "Language-tagged properties (name, description...) are returned in the requested `language` " \
                  "only, or, when none exists in it, in another language marked `fallback: true`. Literals in other " \
                  "languages are omitted, so a missing language tag is not missing data; use sparql_query to see " \
                  "every language of a literal.".freeze

  description "Tool to get entities details from Artsdata Knowledge Graph by entity URI. #{LANGUAGE_NOTE} #{ArtsdataIdRule::TOOL_NOTE} #{ArtsdataSourcesRule::GET_ENTITY_NOTE}"

  request_schema_path = File.expand_path("../schema/get_entity_request_schema.json", __dir__)
  REQUEST_SCHEMA = JSON.parse(File.read(request_schema_path), symbolize_names: true)

  response_schema_path = File.expand_path("../schema/get_entity_response_schema.json", __dir__)
  RESPONSE_SCHEMA = JSON.parse(File.read(response_schema_path), symbolize_names: true)

  input_schema(REQUEST_SCHEMA)
  output_schema(RESPONSE_SCHEMA)

  class << self
    def call(uri:, language: "en")
      ids = [uri.split('/').last]
      client = ArtsdataClient.new
      result = client.get_entity_by_extend_service(ids:, lang: language).first
      result = result.merge("language" => language) if result
      sources = result && client.entity_sources(result["uri"])
      result["sources"] = sources if sources.present?
      MCP::Tool::Response.new([{ type: "text", text: JSON.generate(result) }], structured_content: result)
    end
  end
end

