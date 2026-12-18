# frozen_string_literal: true

# One boot step for Railway: create the database on the first boot, migrate it on later ones,
# and make sure an instance administrator exists before anything listens.
namespace :railway do
  task setup: :environment do
    unless ActiveRecord::Base.connection_pool.schema_migration.table_exists?
      puts "railway: first boot: creating the database and the administrator"
      # All in one transaction: if this container is stopped half-way, Postgres undoes the lot
      # and the next boot starts from an empty database again. No half-made install is possible.
      ActiveRecord::Base.transaction do
        ActiveRecord::Schema.verbose = false
        load Rails.root.join("db/schema.rb").to_s
        ActiveRecord::Base.descendants.each { |model| model.reset_column_information unless model.abstract_class? }
        Rake::Task["railway:admin"].invoke
      end
    end
    Rake::Task["db:prepare"].invoke
    Rake::Task["railway:admin"].invoke
  end

  task admin: :environment do
    next if User.exists?

    user = User.new(
      name: ENV["ADMIN_NAME"].presence || "Admin",
      email: ENV["ADMIN_EMAIL"].to_s.strip.downcase,
      password: ENV["ADMIN_PASSWORD"].to_s,
      email_verified: true,
      is_admin: true
    )
    problem = if ENV["ADMIN_PASSWORD"].to_s.length < 12
      "ADMIN_PASSWORD needs at least 12 characters"
    elsif ENV["ADMIN_PASSWORD"].to_s.bytesize > 72
      "ADMIN_PASSWORD can't be longer than 72 bytes"
    elsif !user.valid?
      field = { email: "ADMIN_EMAIL", password: "ADMIN_PASSWORD", name: "ADMIN_NAME" }
      user.errors.map { |e| "#{field.fetch(e.attribute, e.attribute)} #{e.message}" }.uniq.join("; ")
    end
    if problem
      warn "railway-notice: #{problem}"
      exit 3
    end
    user.save!
    puts "railway: created the administrator #{user.email} (password: ADMIN_PASSWORD)"
  end
end
