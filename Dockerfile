# Loomio from its official image, pinned, with a thin start script for Railway.
# Bump the tag to upgrade: database migrations run on the next boot.
FROM loomio/loomio:3.19.1

# The web app and the background worker run as this user; uploaded images, PDFs and videos
# are processed by upstream's "hotcell" as a third user (10001, created in their image) that
# can read neither the app's secrets nor its files.
RUN groupadd --gid 1000 loomio && \
    useradd --uid 1000 --gid 1000 --groups 10001 --home-dir /tmp --no-create-home --shell /usr/sbin/nologin loomio && \
    chown -R loomio:loomio /loomio/tmp && \
    rm -rf /loomio/storage && ln -s /data/storage /loomio/storage && \
    rm -rf /loomio/public/files && ln -s /data/files /loomio/public/files && \
    ln -s /loomio/tmp/GeoLite2-Country.mmdb /loomio/public/GeoLite2-Country.mmdb

COPY railway/ /usr/local/share/railway/
COPY railway/initializer.rb /loomio/config/initializers/railway.rb
COPY railway/railway.rake /loomio/lib/tasks/railway.rake
RUN chmod 0755 /usr/local/share/railway /usr/local/share/railway/entrypoint.sh && \
    chmod 0644 /usr/local/share/railway/*.rb /usr/local/share/railway/*.rake \
      /loomio/config/initializers/railway.rb /loomio/lib/tasks/railway.rake

# Settings that are the same for every deploy; the template's variables hold the rest.
#   FORCE_SSL               Railway's edge ends TLS; /up (the healthcheck) is exempt upstream
#   HTTP_*_TIMEOUT          Thruster's 30 s default cuts off big uploads on slow lines
#   RAILS_LOG_LEVEL         Thruster already logs one line per request; info adds six
#   LOOMIO_DISABLE_DEMO_GROUPS, FEATURES_DISABLE_THREAD_FROM_MAIL
#                           demo groups belong to loomio.com; mail can't come in on Railway
ENV FORCE_SSL=1 \
    USE_RACK_ATTACK=1 \
    LOOMIO_SYSTEM_RELOAD=1 \
    LOOMIO_DISABLE_DEMO_GROUPS=1 \
    FEATURES_DISABLE_THREAD_FROM_MAIL=1 \
    ACTIVE_STORAGE_SERVICE=local \
    RAILS_LOG_LEVEL=warn \
    HTTP_READ_TIMEOUT=900 \
    HTTP_WRITE_TIMEOUT=900

ENTRYPOINT ["/usr/local/share/railway/entrypoint.sh"]
CMD []
