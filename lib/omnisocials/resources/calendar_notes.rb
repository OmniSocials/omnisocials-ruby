# frozen_string_literal: true

module OmniSocials
  module Resources
    # Calendar notes resource: notes on a calendar day, and manual posts
    # (kind "manual_post"): a placeholder for a post the team makes by hand
    # in a network's own app, for a format or a network OmniSocials does not
    # publish (for example a Story with a poll or a WhatsApp status).
    # OmniSocials never publishes a manual post; with a time, its maker gets
    # a notice in the app's bell at that time, and someone marks it as
    # posted. Reads need the posts:read scope, writes posts:write.
    class CalendarNotes
      def initialize(client)
        @client = client
      end

      # GET /calendar/notes - the notes and manual posts on the calendar, by
      # day: from start_date to end_date (YYYY-MM-DD; default today and the
      # next 30 days, at most 366 days). kind is "note" or "manual_post";
      # state ("planned", "due" or "posted") lists manual posts only, and
      # "due" lists what still waits to be posted. timezone is an IANA name
      # (default the person's OmniSocials setting, else UTC). Returns
      # { "data" => [...], "start_date", "end_date", "timezone" }.
      def list(start_date: nil, end_date: nil, kind: nil, state: nil, timezone: nil)
        @client.request(
          "GET", "/calendar/notes",
          query: {
            "start_date" => start_date,
            "end_date" => end_date,
            "kind" => kind,
            "state" => state,
            "timezone" => timezone
          }
        )
      end

      # GET /calendar/notes/{id} - one note or manual post of the key's
      # workspace (another workspace's id answers 404). timezone sets the
      # zone of "time" and "state".
      def get(note_id, timezone: nil)
        @client.request(
          "GET", "/calendar/notes/#{Internal.path_segment(note_id)}",
          query: { "timezone" => timezone }
        )
      end

      # POST /calendar/notes - add a note (kind "note", the default) or a
      # manual post (kind "manual_post"). title (at most 100) and date
      # (YYYY-MM-DD) are required. A manual post needs 1 to 6 channels
      # (instagram, facebook, tiktok, youtube, linkedin, linkedin_page, x,
      # threads, pinterest, bluesky, mastodon, google_business, telegram,
      # discord, whatsapp, snapchat, reddit, tumblr, wordpress, slack, whop,
      # other) and takes time ("HH:MM", 24 hours, in timezone), format (at
      # most 60) and remind (default true when there is a time; needs a
      # time). color ("#RRGGBB") is for notes. description is at most 500.
      # Returns { "data" => note, "timezone" } (201).
      def create(title:, date:, kind: nil, time: nil, timezone: nil, channels: nil,
                 format: nil, description: nil, remind: nil, color: nil)
        body = Internal.drop_nil(
          {
            "kind" => kind,
            "title" => title,
            "date" => date,
            "time" => time,
            "timezone" => timezone,
            "channels" => channels,
            "format" => format,
            "description" => description,
            "remind" => remind,
            "color" => color
          }
        )
        @client.request("POST", "/calendar/notes", json: body)
      end

      # PATCH /calendar/notes/{id} - change, move or mark as posted. Send at
      # least one field. date moves it (a manual post keeps its time of day
      # in timezone); channels replaces the full list; kind cannot change.
      # posted: true marks a manual post as posted now (a second true
      # changes nothing), posted: false undoes it; posted_url is the https
      # link to the live post, with posted: true or on a posted one.
      #
      # description, time, format, color and posted_url default to NOT_GIVEN
      # (left out); an explicit nil sends null: description: nil and
      # format: nil clear them, time: nil makes a manual post day-only,
      # color: nil puts the default colour back, posted_url: nil removes the
      # link. timezone reads time and a move: send it with time: or date:
      # (alone it answers 400 no_fields). A plain note of a teammate answers 403 forbidden
      # (only its maker changes it); a manual post is the team's.
      def update(note_id, title: nil,
                 description: OmniSocials::NOT_GIVEN,
                 date: nil,
                 time: OmniSocials::NOT_GIVEN,
                 timezone: nil, channels: nil,
                 format: OmniSocials::NOT_GIVEN,
                 remind: nil, color: OmniSocials::NOT_GIVEN, posted: nil,
                 posted_url: OmniSocials::NOT_GIVEN)
        body = Internal.drop_nil(
          {
            "title" => title,
            "date" => date,
            "timezone" => timezone,
            "channels" => channels,
            "remind" => remind,
            "posted" => posted
          }
        )
        # An explicit nil clears these, so it must survive drop_nil;
        # NOT_GIVEN (the default) leaves them out.
        {
          "description" => description,
          "time" => time,
          "format" => format,
          "color" => color,
          "posted_url" => posted_url
        }.each { |key, value| body[key] = value unless value.is_a?(NotGiven) }
        @client.request("PATCH", "/calendar/notes/#{Internal.path_segment(note_id)}", json: body)
      end

      # DELETE /calendar/notes/{id} - delete a note or manual post (a queued
      # bell does not ring). Returns { "data" => { "id", "deleted" => true } }.
      def delete(note_id)
        @client.request("DELETE", "/calendar/notes/#{Internal.path_segment(note_id)}")
      end
    end
  end
end
