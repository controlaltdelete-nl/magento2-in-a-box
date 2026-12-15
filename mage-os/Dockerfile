ARG PHP_VERSION=php74-fpm
FROM ghcr.io/controlaltdelete-nl/magento2-docker-base-images/magento2-base-image:${PHP_VERSION}

ARG MAGEOS_VERSION=1.0.0
ARG MAGEOS_TYPE=project-community-edition
ARG SAMPLE_DATA=false
ARG DISABLE_2FA=true

ENV CI=true
ENV URL=http://localhost/
ENV FLAT_TABLES=false
ENV COMPOSER_ALLOW_SUPERUSER=1
ENV ENABLE_VARNISH=false
ENV ENABLE_CORS=true

COPY scripts/retry retry
COPY scripts/allow-composer-plugins.php scripts/allow-composer-plugins.php

RUN curl -fsSL https://deb.nodesource.com/setup_20.x | bash - && \
    apt-get install -y --no-install-recommends nodejs && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

RUN set -e; \
    ./start-services && \
    composer self-update --2 && \
    echo "[cad] Composer version:" && \
    composer --version && \
    echo "[cad] Downloading & unzipping Magento" && \
    composer create-project --repository-url=https://repo.mage-os.org/ mage-os/project-community-edition:"$MAGEOS_VERSION" /tmp/mage-os --no-install && \
    # cache-backend-file 1.4.9 turns a missing tag file into a warning that fails integration tests
    # on Magento 2.4.7/2.4.8 and Mage-OS 1.x/2.x: https://github.com/colinmollenhour/Cm_Cache_Backend_File/issues/43
    (cd /tmp/mage-os && tmp=$(mktemp) && jq '.conflict["colinmollenhour/cache-backend-file"] = ">=1.4.9"' composer.json > "$tmp" && mv "$tmp" composer.json && COMPOSER_NO_SECURITY_BLOCKING=1 composer update --no-security-blocking) && \
    rsync -a /tmp/mage-os/ /data/ && \
    echo "[cad] Allowing composer plugins" && \
    php scripts/allow-composer-plugins.php && \
    rm scripts/allow-composer-plugins.php && \
    echo "[cad] Updating XML" && \
    if [ -f "/data/vendor/magento/module-inventory-catalog/etc/communication.xml" ]; then sed -i 's/is_synchronous="false"//g' /data/vendor/magento/module-inventory-catalog/etc/communication.xml; fi && \
    if [ -f "/data/vendor/magento/module-inventory-sales/etc/communication.xml" ]; then sed -i 's/is_synchronous="false"//g' /data/vendor/magento/module-inventory-sales/etc/communication.xml; fi && \
    if [ -f "/data/vendor/magento/module-inventory-indexer/etc/communication.xml" ]; then sed -i 's/is_synchronous="false"//g' /data/vendor/magento/module-inventory-indexer/etc/communication.xml; fi && \
    composer dump-autoload && \
    echo "[cad] Running Magento setup:install" && \
    php bin/magento setup:install --backend-frontname=admin --session-save=db --db-host=127.0.0.1 --db-name=magento --db-user=magento --db-password=password --base-url=http://localhost --timezone=Europe/Amsterdam --currency=EUR --admin-user=exampleuser --admin-password=examplepassword123 --admin-email=user@example.com --admin-firstname=Example --admin-lastname=Example --use-rewrites=1 --use-sample-data && \
    echo "[cad] Setting developer mode" && \
    php bin/magento deploy:mode:set developer && \
    if [ "${SAMPLE_DATA}" = "true" ] && [ "$MAGEOS_VERSION" != "alpha2" ]; then echo "[cad] Running php bin/magento sampledata:deploy"; php bin/magento sampledata:deploy; fi && \
    if [ "${SAMPLE_DATA}" = "true" ] && [ "$MAGEOS_VERSION" = "alpha2" ]; then echo "[cad] Installing sampledata"; composer require mage-os/module-bundle-sample-data mage-os/module-catalog-sample-data mage-os/module-sales-sample-data mage-os/module-customer-sample-data mage-os/module-cms-sample-data mage-os/module-widget-sample-data mage-os/module-theme-sample-data mage-os/module-downloadable-sample-data mage-os/module-wishlist-sample-data mage-os/module-review-sample-data mage-os/module-tax-sample-data mage-os/module-catalog-rule-sample-data mage-os/module-configurable-sample-data mage-os/module-product-links-sample-data mage-os/module-sales-rule-sample-data mage-os/module-msrp-sample-data mage-os/module-grouped-product-sample-data mage-os/module-swatches-sample-data mage-os/module-offline-shipping-sample-data magento/sample-data-media --ignore-platform-reqs; fi && \
    if [ "${SAMPLE_DATA}" = "true" ]; then echo "[cad] Running setup:upgrade" && ./retry "php bin/magento setup:upgrade"; fi && \
    if [ "${DISABLE_2FA}" = "true" ] && grep -q "'Magento_TwoFactorAuth'" "app/etc/config.php"; then tfa_mods="Magento_TwoFactorAuth"; grep -q "'Magento_AdminAdobeImsTwoFactorAuth'" "app/etc/config.php" && tfa_mods="$tfa_mods Magento_AdminAdobeImsTwoFactorAuth"; echo "[cad] Disabling $tfa_mods"; php bin/magento module:disable $tfa_mods -f; fi && \
    php bin/magento setup:static-content:deploy en_US -f -j 12 && \
    php bin/magento setup:di:compile && \
    php bin/magento indexer:reindex && \
    mkdir -p extensions && \
    composer config repositories.dev-extensions path extensions/* && \
    # bitexpert/phpstan-magento 0.40 to 0.43 break on phpstan/phpstan 2.2.10 and up:
    # https://github.com/bitExpert/phpstan-magento/issues/356
    # Older magento-coding-standard versions lock Rector to PHPStan 1, which needs 0.32 or lower.
    composer require --dev "phpstan/phpstan:^1.12 || ^2.0" "bitexpert/phpstan-magento:<0.40 || >=0.44" "phpstan/extension-installer:^1.4" --no-update && \
    composer update phpstan/phpstan bitexpert/phpstan-magento phpstan/extension-installer rector/rector && \
    composer clear-cache && \
    find vendor -name .git -type d -exec rm -rf {} + && \
    rm -rf var/cache/* var/log/* var/page_cache/* var/report/* /tmp/mage-os && \
    ./stop-services

RUN cp /etc/nginx/available/magento.conf /etc/nginx/conf.d/default.conf
COPY templates/install-config-mysql.php dev/tests/integration/etc/
COPY templates/post-install-setup-command-config.php dev/tests/integration/etc/
COPY entrypoint.sh entrypoint.sh

COPY scripts/change-base-url change-base-url
COPY scripts/bulk-config-set bulk-config-set
COPY scripts/install-composer-package install-composer-package
COPY scripts/disable-2fa disable-2fa
COPY scripts/patch-phpunit-xml.php patch-phpunit-xml.php

RUN chmod +x change-base-url && \
    chmod +x bulk-config-set && \
    php patch-phpunit-xml.php && \
    rm patch-phpunit-xml.php

# Healthy once the entrypoint finished (see READY_MARKER in entrypoint.sh), MySQL answers and
# the storefront responds on port 80, which is Varnish when ENABLE_VARNISH=true.
HEALTHCHECK --interval=10s --timeout=30s --start-period=300s --retries=3 \
    CMD test -f /tmp/entrypoint-ready && mysqladmin -u root ping --silent && curl -fsS -o /dev/null --max-time 25 http://localhost/ || exit 1

ENTRYPOINT ["/bin/bash", "entrypoint.sh"]

EXPOSE 80 3306
