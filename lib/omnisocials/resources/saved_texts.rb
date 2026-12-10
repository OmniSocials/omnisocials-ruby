# frozen_string_literal: true

module OmniSocials
  module Resources
    # Saved texts resource: a first comment or a DM the workspace saved once
    # under a name, to pick again next to the field in the app (the Saved
    # menu). A pick copies the text, nothing points at the saved text: pass
    # `text` as a channel's first_comment on posts.create, or as an
    # automation's actions["dm"]["text"] (and `button` as
    # actions["dm"]["button"]).
    #
    # Uses the posts:read / posts:write scopes; reading also needs a role that
    # may create and schedule posts or use the social inbox (403
    # insufficient_permission). Errors carry invalid_kind, name_required,
    # text_required, text_too_long, invalid_button, duplicate_name,
    # no_fields, kind_cannot_change (400), not_found (404) and
    # saved_text_limit (409, 200 per kind per workspace).
    class SavedTexts
      def initialize(client)
        @client = client
      end

      # GET /saved-texts - the workspace's saved texts.
      #
      # `kind` lists only first comments ("first_comment") or DMs ("dm");
      # without it both kinds come back, ordered by kind, then name. Each item
      # is { "id", "kind", "name", "text", "button", "created_at",
      # "updated_at" } ("button" is { "title", "url" } or nil).
      def list(kind: nil)
        @client.request("GET", "/saved-texts", query: { "kind" => kind })
      end

      # GET /saved-texts/{id} - one saved text.
      def get(saved_text_id)
        @client.request("GET", "/saved-texts/#{Internal.path_segment(saved_text_id)}")
      end

      # POST /saved-texts - save a text.
      #
      # A first comment holds 1 to 2,200 characters, a DM 1 to 1,000 (640 with
      # a button); a longer text is refused, never cut. `button`
      # ({ "title" => ..., "url" => "https://..." }) is for a DM only. The
      # name is unique per kind in the workspace (case-insensitive).
      def create(kind:, name:, text:, button: nil)
        body = Internal.drop_nil({ "kind" => kind, "name" => name, "text" => text, "button" => button })
        @client.request("POST", "/saved-texts", json: body)
      end

      # PATCH /saved-texts/{id} - change the name, the text or the button. A
      # keyword you leave out keeps its value.
      #
      # Pass button: nil explicitly to remove the button; omit it to keep the
      # stored one. The kind never changes.
      def update(saved_text_id, name: nil, text: nil, button: OmniSocials::NOT_GIVEN)
        body = Internal.drop_nil({ "name" => name, "text" => text })
        body["button"] = button unless button.is_a?(NotGiven)
        @client.request("PATCH", "/saved-texts/#{Internal.path_segment(saved_text_id)}", json: body)
      end

      # DELETE /saved-texts/{id} - delete a saved text. Returns nil (204).
      def delete(saved_text_id)
        @client.request("DELETE", "/saved-texts/#{Internal.path_segment(saved_text_id)}")
      end
    end
  end
end
