require "json"
require "time"

module News
  # What the news site reads of the database of a data repository: entries.sqlite (editor: core/src/sqlite-rows.ts), the same file every client
  # gets. The site decides itself what it makes of it: the published news (an entry of the type `content` and the kind `news` whose moment of
  # publication has come), with the text, the authors (and the function they are named in), and the dates of the events they are about. A database without news gives a site without news.
  class Database
    # The form of entries.sqlite this reads (core/scripts/sqlite-write.ts, SQLITE_VERSION): another one is an error, not a guess.
    VERSION = 3

    def initialize(path)
      raise "#{path} does not exist: make it with bin/data (or set DATABASE_FILE)" unless File.exist?(path)
      @path = path
    end

    # The published news at `now` in the form `Feed` takes: {"generated" => ..., "items" => [...]}.
    def feed_data(now: Time.now)
      require "sqlite3"
      db = SQLite3::Database.new(@path, readonly: true)
      version = db.get_first_value("PRAGMA user_version")
      raise "#{@path} has version #{version}, this reads version #{VERSION}: make it again with the editor of the same state (gh workflow run validate.yml in the data repository)" unless version == VERSION
      items = db.execute("SELECT id, title, data FROM entries WHERE type = 'content' AND kind = 'news'").filter_map { |id, title, json| item(db, now, id, title, JSON.parse(json)) }
      { "generated" => generated(db, now), "items" => items }
    ensure
      db&.close
    end

    private

    def item(db, now, id, title, data)
      published = data["published_at"].to_s
      return if published.empty? || Time.iso8601(published) > now
      text = db.get_first_value("SELECT markdown FROM texts WHERE entry = ? AND role = 'body'", id)
      authors = Array(data["authors"]).filter_map do |author|
        name = db.get_first_value("SELECT title FROM entries WHERE id = ?", author)
        function = db.get_first_value("SELECT function FROM refs WHERE from_id = ? AND to_id = ? AND field = 'authors'", [id, author])
        { "id" => author, "name" => name, "function" => function } if name
      end
      events = Array(data["about"]).filter_map { |about| next_date(db, about, now) }
      { "id" => id, "title" => title, "published_at" => published, "text" => text.to_s.strip, "authors" => authors, "events" => events }
    rescue ArgumentError # a moment that is no time
      nil
    end

    # The date of an event an item is about that is the next one (the last one when all are past), as the calendar has it; nil for what is no event.
    def next_date(db, entry, now)
      today = News.berlin_day(now).to_s
      all = db.execute("SELECT start, \"end\", data FROM dates WHERE entry = ? ORDER BY start", entry)
      row = all.find { |start, finish, _| (finish || start)[0, 10] >= today } || all.last
      JSON.parse(row[2]) if row
    end

    # The moment the database was made (shown as "Stand"); the moment of the build for a database that does not say.
    def generated(db, now)
      (db.get_first_value("SELECT value FROM meta WHERE key = 'generated'") || now.utc.iso8601(3)).to_s
    end
  end
end
