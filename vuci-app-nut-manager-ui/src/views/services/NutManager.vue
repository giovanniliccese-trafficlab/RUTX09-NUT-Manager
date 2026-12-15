<template>
  <div>
    <div class="nut-tabs">
      <button v-for="t in tabs" :key="t.id" type="button"
        class="nut-tab" :class="{ 'nut-tab--active': activeTab===t.id, 'nut-tab--disabled': t.disabled }"
        :disabled="t.disabled" @click="activeTab = t.id">
        {{ t.label }}
      </button>
    </div>

    <!-- ============ DASHBOARD ============ -->
    <div v-show="activeTab==='dashboard'">
      <div class="nut-section">
        <h3 class="nut-section__title">{{ $t('UPS Dashboard') }}</h3>
        <div v-if="upsData">
          <div class="nut-gauge-row">
            <div class="nut-gauge">
              <div class="nut-gauge__ring" :style="gaugeStyle">
                <div class="nut-gauge__value">{{ upsVal('battery.charge') || '-' }}<span class="nut-gauge__unit">%</span></div>
              </div>
              <div class="nut-gauge__label">{{ $t('Battery Charge') }}</div>
            </div>
            <div class="nut-status-pill" :class="'nut-status-pill--' + statusLevel">
              {{ statusLabel }}
            </div>
          </div>

          <div class="nut-info-grid">
            <div class="nut-info-item"><span>{{ $t('Manufacturer') }}</span><strong>{{ upsVal('device.mfr','ups.mfr') || '-' }}</strong></div>
            <div class="nut-info-item"><span>{{ $t('Model') }}</span><strong>{{ upsVal('device.model','ups.model') || '-' }}</strong></div>
            <div class="nut-info-item"><span>{{ $t('Serial Number') }}</span><strong>{{ upsVal('device.serial','ups.serial') || '-' }}</strong></div>
            <div class="nut-info-item"><span>{{ $t('Battery Type') }}</span><strong>{{ upsVal('battery.type') || '-' }}</strong></div>
            <div class="nut-info-item" v-if="upsVal('battery.capacity')"><span>{{ $t('Battery Capacity') }}</span><strong>{{ upsVal('battery.capacity') }} Ah</strong></div>
            <div class="nut-info-item"><span>{{ $t('Battery Voltage') }}</span><strong>{{ upsVal('battery.voltage') || '-' }} V ({{ $t('nominal') }} {{ upsVal('battery.voltage.nominal') || '-' }} V)</strong></div>
            <div class="nut-info-item"><span>{{ $t('Battery Runtime') }}</span><strong>{{ formatRuntime(upsVal('battery.runtime')) }}</strong></div>
            <div class="nut-info-item"><span>{{ $t('Input Voltage') }}</span><strong>{{ upsVal('input.voltage') || '-' }} V ({{ $t('nominal') }} {{ upsVal('input.voltage.nominal') || '-' }} V)</strong></div>
            <!-- "output.power.percent" non e' una variabile NUT ufficiale (non in apas02.html),
                 ma e' quello che il driver riello_usb riporta davvero al posto di "ups.load"
                 per lo stesso concetto (% di carico) - tenuto come fallback osservato, non
                 da specifica. -->
            <div class="nut-info-item"><span>{{ $t('Load') }}</span><strong>{{ upsVal('ups.load','output.power.percent') || '-' }} %</strong></div>
            <div class="nut-info-item"><span>{{ $t('Nominal Power') }}</span><strong>{{ upsVal('ups.realpower.nominal') || '-' }} W</strong></div>
            <div class="nut-info-item"><span>{{ $t('Firmware') }}</span><strong>{{ upsVal('ups.firmware') || '-' }}</strong></div>
          </div>
        </div>
        <p v-else>{{ statusText }}</p>
        <div style="margin-top:10px">
          <tlt-button @click="refreshStatus">{{ $t("Refresh Status") }}</tlt-button>
        </div>
      </div>
    </div>

    <!-- ============ COMANDI ============ -->
    <div v-show="activeTab==='commands'">
      <div class="nut-section">
        <h3 class="nut-section__title">{{ $t('Available Commands') }}</h3>
        <p v-if="!commands.length && !commandsLoading">
          {{ $t('No instant commands reported by the driver, or the UPS is not reachable yet.') }}
        </p>
        <ul class="nut-checklist" v-else>
          <li v-for="cmd in commands" :key="cmd.name">
            <span>
              <strong>{{ cmd.name }}</strong>
              <template v-if="cmd.description && cmd.description !== 'Description unavailable'"> - {{ cmd.description }}</template>
            </span>
            <tlt-button size="small" :loading="executingCommand===cmd.name" @click="execCommand(cmd.name)">
              {{ $t("Run") }}
            </tlt-button>
          </li>
        </ul>
        <div style="margin-top:14px">
          <tlt-button :loading="commandsLoading" @click="loadCommands">{{ $t("Refresh Commands") }}</tlt-button>
        </div>
        <p v-if="commandResult" style="margin-top:10px;white-space:pre-wrap">{{ commandResult }}</p>
      </div>
    </div>

    <!-- ============ WEBHOOK ============ -->
    <div v-show="activeTab==='webhooks'">
      <div class="nut-section">
        <h3 class="nut-section__title">{{ $t('Webhooks') }}</h3>

        <div v-if="!editingWebhook">
          <p v-if="!webhooks.length && !webhooksLoading">
            {{ $t('No webhooks configured yet.') }}
          </p>
          <table class="nut-webhook-table" v-else>
            <thead>
              <tr>
                <th>{{ $t('Name') }}</th>
                <th>{{ $t('Last send') }}</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr v-for="wh in webhooks" :key="wh.id">
                <td>
                  <strong>{{ wh.name }}</strong><br />
                  <span class="nut-webhook-table__url">{{ wh.url }}</span>
                </td>
                <td>
                  <template v-if="wh.last_send_ts">
                    <span :class="'nut-lastsend nut-lastsend--' + (wh.last_send_rc==='0' ? 'ok' : 'error')">
                      {{ wh.last_send_rc==='0' ? '✓' : '✗' }}
                    </span>
                    {{ formatLastSend(wh.last_send_ts) }}
                  </template>
                  <template v-else>{{ $t('never sent') }}</template>
                </td>
                <td class="nut-webhook-table__actions">
                  <button
                    class="nut-icon-btn"
                    :disabled="togglingWebhookId===wh.id"
                    :title="wh.enabled==='0' ? $t('Enable') : $t('Disable')"
                    @click="toggleWebhook(wh)"
                  >{{ wh.enabled==='0' ? '▶' : '⏸' }}</button>
                  <button class="nut-icon-btn" :title="$t('Edit')" @click="editWebhook(wh)">✎</button>
                  <button
                    class="nut-icon-btn nut-icon-btn--danger"
                    :disabled="deletingWebhookId===wh.id"
                    :title="$t('Delete')"
                    @click="deleteWebhook(wh.id)"
                  >🗑</button>
                </td>
              </tr>
            </tbody>
          </table>
          <div style="margin-top:14px">
            <tlt-button type="primary" @click="newWebhook">{{ $t('Add Webhook') }}</tlt-button>
            <tlt-button :loading="webhooksLoading" @click="loadWebhooks">{{ $t('Refresh') }}</tlt-button>
          </div>
        </div>

        <div v-else class="nut-webhook-form">
          <label>
            {{ $t('Name') }}
            <input v-model="editingWebhook.name" type="text" maxlength="64" />
          </label>
          <label>
            {{ $t('URL') }}
            <input v-model="editingWebhook.url" type="text" maxlength="255" placeholder="https://example.com/webhook" />
          </label>
          <label class="nut-webhook-form__checkbox">
            <input type="checkbox" v-model="editingWebhook.enabled" /> {{ $t('Enabled') }}
          </label>

          <label>
            {{ $t('Trigger') }}
            <select v-model="editingWebhook.trigger_mode">
              <option value="time">{{ $t('On a schedule') }}</option>
              <option value="event">{{ $t('On UPS events') }}</option>
              <option value="both">{{ $t('Both') }}</option>
            </select>
          </label>

          <div v-if="editingWebhook.trigger_mode!=='event'">
            <label>
              {{ $t('Every') }}
              <span class="nut-webhook-form__inline">
                <input v-model.number="editingWebhook.interval_value" type="number" min="1" style="width:70px" />
                <select v-model="editingWebhook.interval_unit">
                  <option value="minutes">{{ $t('minutes') }}</option>
                  <option value="hours">{{ $t('hours') }}</option>
                </select>
              </span>
            </label>
          </div>

          <div v-if="editingWebhook.trigger_mode!=='time'">
            <p style="margin-bottom:6px">{{ $t('Send as soon as the event occurs:') }}</p>
            <p style="font-size:12px;font-weight:bold;margin:4px 0">{{ $t('UPS events') }}</p>
            <label v-for="ev in webhookEventsAvailable" :key="ev" class="nut-webhook-form__checkbox nut-webhook-form__checkbox--inline">
              <input type="checkbox" :value="ev" v-model="editingWebhook.eventsArr" /> {{ ev }}
            </label>
            <!-- rev.1.0.75: eventi "router", rilevati dal dispatcher (reboot, mobile data,
                 segnale, consumo dati) - niente a che vedere con upsc/ups.status. -->
            <p style="font-size:12px;font-weight:bold;margin:8px 0 4px">{{ $t('Router events') }}</p>
            <label v-for="ev in webhookRouterEventsAvailable" :key="ev" class="nut-webhook-form__checkbox nut-webhook-form__checkbox--inline">
              <input type="checkbox" :value="ev" v-model="editingWebhook.eventsArr" /> {{ ev }}
            </label>
            <div v-if="editingWebhook.eventsArr.includes('SIGNAL_LOW')" style="margin-top:6px">
              <label>
                {{ $t('Signal threshold (quality, lower = worse — fires at or below this value)') }}
                <input v-model.number="editingWebhook.signal_threshold" type="number" min="0" max="100" style="width:90px" />
              </label>
            </div>
            <div v-if="editingWebhook.eventsArr.includes('DATALIMIT')" style="margin-top:6px">
              <label>
                {{ $t('Data limit (MB)') }}
                <span class="nut-webhook-form__inline">
                  <input v-model.number="editingWebhook.datalimit_mb" type="number" min="1" style="width:90px" />
                  <select v-model="editingWebhook.datalimit_period">
                    <option value="day">{{ $t('per day') }}</option>
                    <option value="week">{{ $t('per week') }}</option>
                    <option value="month">{{ $t('per month') }}</option>
                  </select>
                </span>
              </label>
            </div>
          </div>

          <label>{{ $t('Values to send') }}</label>
          <!-- rev.1.0.74: elenco diviso in 3 gruppi (UPS/Router/SIM) invece di una lista unica,
               per non farla diventare lunghissima ora che si possono includere anche dati di
               sistema e SIM oltre a quelli UPS. -->
          <details class="nut-webhook-fieldgroup" open>
            <summary>{{ $t('UPS data') }}</summary>
            <div class="nut-webhook-fields">
              <p v-if="!editingWebhook.fieldRowsUps.length" style="font-size:12px;color:var(--theme-text-subtle, #677488)">
                {{ $t('No UPS data available yet — open the Dashboard tab once, then come back here.') }}
              </p>
              <div v-for="row in editingWebhook.fieldRowsUps" :key="row.key" class="nut-webhook-fields__row">
                <label class="nut-webhook-form__checkbox">
                  <input type="checkbox" v-model="row.checked" /> {{ row.key }}
                </label>
                <input v-if="row.checked" v-model="row.outname" type="text" maxlength="64" :placeholder="row.key" />
              </div>
            </div>
          </details>
          <details class="nut-webhook-fieldgroup">
            <summary>{{ $t('Router data') }}</summary>
            <div class="nut-webhook-fields">
              <p v-if="!editingWebhook.fieldRowsRouter.length" style="font-size:12px;color:var(--theme-text-subtle, #677488)">
                {{ $t('No router data available right now.') }}
              </p>
              <div v-for="row in editingWebhook.fieldRowsRouter" :key="row.key" class="nut-webhook-fields__row">
                <label class="nut-webhook-form__checkbox">
                  <input type="checkbox" v-model="row.checked" /> {{ row.key }}
                </label>
                <input v-if="row.checked" v-model="row.outname" type="text" maxlength="64" :placeholder="row.key" />
              </div>
            </div>
          </details>
          <details class="nut-webhook-fieldgroup">
            <summary>{{ $t('SIM data') }}</summary>
            <div class="nut-webhook-fields">
              <p v-if="!editingWebhook.fieldRowsSim.length" style="font-size:12px;color:var(--theme-text-subtle, #677488)">
                {{ $t('No SIM data available right now.') }}
              </p>
              <div v-for="row in editingWebhook.fieldRowsSim" :key="row.key" class="nut-webhook-fields__row">
                <label class="nut-webhook-form__checkbox">
                  <input type="checkbox" v-model="row.checked" /> {{ row.key }}
                </label>
                <input v-if="row.checked" v-model="row.outname" type="text" maxlength="64" :placeholder="row.key" />
              </div>
            </div>
          </details>

          <div style="margin-top:10px">
            <tlt-button type="primary" :loading="savingWebhook" @click="saveWebhook">{{ $t('Save') }}</tlt-button>
            <tlt-button @click="cancelEditWebhook">{{ $t('Cancel') }}</tlt-button>
          </div>
        </div>
      </div>
    </div>

    <!-- ============ STATO ============ -->
    <div v-show="activeTab==='status'">
      <div class="nut-section">
        <h3 class="nut-section__title">{{ $t('NUT Manager Status') }}</h3>
        <div :class="'status-badge status-badge--' + overallStatus.level">
          {{ overallStatus.label }}
        </div>
        <p style="margin-top:8px">{{ overallStatus.hint }}</p>
      </div>

      <div class="nut-section">
        <h3 class="nut-section__title">{{ $t('Setup Checklist') }}</h3>
        <ul class="nut-checklist">
          <li>
            <span>{{ installStatus.packages_installed ? "✅" : "❌" }} {{ $t("NUT base packages installed") }}</span>
            <tlt-button v-if="!installStatus.packages_installed" size="small"
              :disabled="!installStatus.driver_saved" :loading="installingDriver" @click="installDriver">
              {{ installStatus.driver_saved ? $t("Install") : $t("Select a driver first") }}
            </tlt-button>
          </li>
          <li>
            <span>{{ installStatus.driver_pkg_installed ? "✅" : "❌" }} {{ $t("Selected driver package installed") }}</span>
            <tlt-button v-if="!installStatus.driver_pkg_installed" size="small"
              :disabled="!installStatus.driver_saved" :loading="installingDriver" @click="installDriver">
              {{ installStatus.driver_saved ? $t("Install") : $t("Select a driver first") }}
            </tlt-button>
          </li>
          <li>
            <span>{{ installStatus.acl_bridge_mounted ? "✅" : "❌" }} {{ $t("Permissions bridge active") }}</span>
            <tlt-button v-if="!installStatus.acl_bridge_mounted" size="small" :loading="fixingAcl" @click="fixAcl">
              {{ $t("Fix") }}
            </tlt-button>
          </li>
          <li>
            <span>{{ installStatus.nut_conf_generated ? "✅" : "❌" }} {{ $t("Configuration files generated") }}</span>
            <tlt-button v-if="!installStatus.nut_conf_generated" size="small" :loading="applying" @click="applyConfig">
              {{ $t("Apply") }}
            </tlt-button>
          </li>
          <li>
            <span>{{ installStatus.service_running ? "✅" : "❌" }} {{ $t("NUT service running") }}</span>
            <tlt-button v-if="!installStatus.service_running" size="small" :loading="applying" @click="applyConfig">
              {{ $t("Start / Restart") }}
            </tlt-button>
          </li>
        </ul>
      </div>

      <div class="nut-section" v-if="installStatus.boot_starting">
        <p class="nut-hint">⏳ {{ $t("Service starting... please wait! Automatic setup after a reboot can take about 90 seconds.") }}</p>
      </div>

      <div class="nut-section">
        <h3 class="nut-section__title">{{ $t('UPS Status') }}</h3>
        <code style="white-space:pre-wrap">{{ statusText }}</code>
        <div style="margin-top:10px">
          <tlt-button @click="refreshStatus">{{ $t("Refresh Status") }}</tlt-button>
        </div>
      </div>

      <div class="nut-section" v-if="installStatus.config_present && !installStatus.packages_installed">
        <h3 class="nut-section__title">{{ $t('Installation Notice') }}</h3>
        <p>{{ $t("Configuration found but NUT packages are missing (likely after a firmware update). Click below to reinstall and reapply your saved configuration.") }}</p>
        <tlt-button type="warning" @click="restoreInstall" :loading="restoring">{{ $t("Ripristina") }}</tlt-button>
        <p v-if="restoreMessage">{{ restoreMessage }}</p>
      </div>
    </div>

    <!-- ============ CONFIGURAZIONE ============ -->
    <div v-show="activeTab==='config'">
      <vuci-form v-slot="{ uciData }" config="nut_manager">
        <vuci-named-section v-slot="{ s }" :title="$t('UPS Driver Configuration')"
          :uci-data="uciData" :endpoints="[{ endpoint: 'nut_manager_driver_c/config' }]"
          name="driver" data-key="driver">
          <vuci-form-item-input :uci-section="s" :label="$t('UPS Name')" name="name"
            maxlength="32" :help="$t('Short identifier used internally. Letters and numbers only, no spaces.')" />
          <vuci-form-item-select v-if="!driversLoading" :uci-section="s" :label="$t('Driver')"
            name="driver" :options="driverOptions"
            :help="$t('NUT driver matching your UPS hardware. usbhid-ups covers most modern USB UPS units.')" />
          <vuci-form-item-input v-if="driversLoading" :uci-section="s" :label="$t('Driver')"
            name="driver" :placeholder="$t('Loading available drivers...')" :disabled="true" />
          <vuci-form-item-input :uci-section="s" :label="$t('Port')" name="port" maxlength="64"
            :help="$t('Device port. auto works for most USB UPS units; use /dev/ttyUSB0 for serial devices.')" />
          <vuci-form-item-input :uci-section="s" :label="$t('Description')" name="desc"
            maxlength="128" rules="uciname"
            :help="$t('Free-text label for this UPS. Use underscores instead of spaces (e.g. My_UPS).')" />
          <vuci-form-item-input :uci-section="s" :label="$t('Poll Interval (seconds)')"
            name="pollinterval" rules="uinteger"
            :help="$t('How often in seconds the driver polls the UPS. Lower values react faster but increase load on some USB UPS models.')" />
        </vuci-named-section>

        <vuci-named-section v-slot="{ s }" :title="$t('NUT Server Configuration')"
          :uci-data="uciData" :endpoints="[{ endpoint: 'nut_manager_server_c/config' }]"
          name="server" data-key="server">
          <vuci-form-item-select :uci-section="s" :label="$t('Server Mode')" name="mode"
            :options="modeOptions"
            :help="$t('Standalone: monitors the UPS locally. Network Server: also exposes the UPS to other machines. Network Client: monitors a UPS served by another NUT server.')" />
          <vuci-form-item-input :uci-section="s" :label="$t('Listen Address')" name="listen_address"
            maxlength="64" :help="$t('Address the NUT server listens on. Use 0.0.0.0 to accept connections from any interface.')" />
          <vuci-form-item-input :uci-section="s" :label="$t('Listen Port')" name="listen_port"
            rules="port" :help="$t('TCP port for the NUT server. 3493 is the standard NUT port.')" />
          <vuci-form-item-input :uci-section="s" :label="$t('Reconnection Attempts')" name="connect_retries"
            rules="uinteger"
            :help="$t('Some UPS models (e.g. Riello) connect intermittently: the driver may fail on the first try but succeed after a restart. Number of attempts made by Apply & Restart NUT before giving up. Default 2.')" />
        </vuci-named-section>

        <vuci-named-section v-slot="{ s }" :title="$t('UPS Monitor Configuration')"
          :uci-data="uciData" :endpoints="[{ endpoint: 'nut_manager_monitor_c/config' }]"
          name="monitor" data-key="monitor">
          <vuci-form-item-input :uci-section="s" :label="$t('Shutdown Command')" name="shutdowncmd"
            maxlength="256" :help="$t('Command executed when the UPS reports critically low battery. Default /sbin/poweroff safely shuts down the router.')" />
          <vuci-form-item-input :uci-section="s" :label="$t('Minimum Supplies')" name="minsupplies"
            rules="uinteger" :help="$t('Minimum number of power supplies that must be receiving power. Leave at 1 for a single UPS.')" />
        </vuci-named-section>
      </vuci-form>

      <div class="nut-section">
        <h3 class="nut-section__title">{{ $t('Apply Configuration') }}</h3>
        <p>{{ $t("After saving the fields above with Save & Apply, click here to regenerate the NUT service files and restart the services.") }}</p>
        <tlt-button type="primary" @click="applyConfig" :loading="applying">{{ $t("Apply & Restart NUT") }}</tlt-button>
        <p v-if="applyMessage" style="white-space:pre-line">{{ applyMessage }}</p>
        <p v-if="retryStatusText" class="nut-hint">{{ retryStatusText }}</p>
      </div>

      <div class="nut-section">
        <h3 class="nut-section__title">{{ $t('USB Reset') }}</h3>
        <p>{{ $t("If the UPS driver gets stuck and a normal Apply & Restart doesn't fix it, this forces a software disconnect/reconnect of the UPS USB cable (equivalent to unplugging and replugging it physically), then restarts the NUT services automatically.") }}</p>
        <tlt-button type="warning" @click="confirmUsbReset" :loading="usbResetting">{{ $t("Reset USB & Restart NUT") }}</tlt-button>
        <p v-if="usbResetMessage" style="white-space:pre-line">{{ usbResetMessage }}</p>
        <p v-if="retryStatusText" class="nut-hint">{{ retryStatusText }}</p>
      </div>
    </div>

    <!-- ============ INFO ============ -->
    <div v-show="activeTab==='info'">
      <div class="nut-section">
        <h3 class="nut-section__title">{{ $t('Plugin Information') }}</h3>
        <div class="nut-info-grid">
          <div class="nut-info-item"><span>{{ $t('Plugin') }}</span><strong>NUT Manager</strong></div>
          <div class="nut-info-item"><span>{{ $t('Version') }}</span><strong>{{ pluginVersion }}</strong></div>
          <div class="nut-info-item"><span>{{ $t('Build Date') }}</span><strong>{{ pluginBuildDate }}</strong></div>
          <div class="nut-info-item"><span>{{ $t('Based on') }}</span><strong>Network UPS Tools 2.8.1</strong></div>
        </div>
        <p style="margin-top:12px">{{ $t('Custom VUCI package to install, configure and monitor Network UPS Tools (NUT) on RUTOS routers.') }}</p>
      </div>
    </div>
  </div>
</template>

<script>
// Unica fonte della versione mostrata nel tab Info: da aggiornare qui ad ogni revisione.
// L'utente ha chiesto di allineare anche il numero di versione del pacchetto .ipk
// (es. vuci-app-nut-manager-api_1.0.39_cortexa7hf-neon-vfpv4.ipk) a questo stesso numero -
// quella parte va fatta nel file che definisce PKG_VERSION per il build system Puffin SDK,
// che non e' incluso nei sorgenti condivisi con noi (vedi messaggio in chat).
// Allineata a "version" in package.json di entrambi i pacchetti (api e ui), cosi' il numero
// mostrato nel tab Info e' lo stesso che compare nel nome del file .ipk generato dalla build.
const PLUGIN_VERSION = "1.0.78";
const PLUGIN_BUILD_DATE = "2026-12-03";

export default {
  data() {
    return {
      pluginVersion: PLUGIN_VERSION,
      pluginBuildDate: PLUGIN_BUILD_DATE,
      // rev.1.0.74: la scheda iniziale viene decisa a runtime in mounted() (Dashboard se tutto
      // funziona, Configuration altrimenti) appena installStatus e' disponibile - "status" qui
      // e' solo un placeholder per i brevissimi istanti prima che quella decisione sia presa
      // (nessun tab la mostra visibilmente, v-show su un valore che ancora non corrisponde).
      activeTab: "status",
      _initialTabDecided: false,
      statusText: "-",
      upsData: null,
      routerData: null,
      simData: null,
      installStatus: { config_present:false, driver_saved:"", packages_installed:false,
        driver_pkg_installed:false, acl_bridge_mounted:false, nut_conf_generated:false, service_running:false,
        boot_starting:false, retry_status:"-" },
      restoring:false, restoreMessage:"", applying:false, applyMessage:"",
      usbResetting:false, usbResetMessage:"",
      installingDriver:false, fixingAcl:false, driversLoading:true, driverOptions:[],
      commands:[], commandsLoading:false, executingCommand:"", commandResult:"",
      webhooks:[], webhooksLoading:false, editingWebhook:null, savingWebhook:false, deletingWebhookId:"",
      togglingWebhookId:"",
      // rev.1.0.75: eventi UPS (NUT) + eventi "router" (rilevati dal dispatcher via uptime/
      // stato interfacce mobile/segnale/traffico - vedi nut-manager-webhook-dispatch.sh).
      webhookEventsAvailable: ["ONBATT","ONLINE","LOWBATT","REPLBATT","COMMBAD","COMMOK"],
      webhookRouterEventsAvailable: ["REBOOT","MOBILE_UP","MOBILE_DOWN","SIGNAL_LOW","DATALIMIT"],
      modeOptions: [["standalone",this.$t("Standalone")],["netserver",this.$t("Network Server")],["netclient",this.$t("Network Client")]],
    };
  },
  computed: {
    // rev.1.0.73: "Apply & Restart NUT" ora lancia i tentativi di riconnessione in background
    // sul router (vedi nut-manager-apply.sh) invece di farli dentro la chiamata ubus sincrona
    // (che altrimenti poteva andare in timeout - "ubus call returned no result"). Il progresso
    // arriva qui tramite polling di installStatus.retry_status ("stato:tentativo:totale").
    retryStatusText() {
      const raw = this.installStatus.retry_status;
      if (!raw || raw === "-") return "";
      const parts = raw.split(":");
      const state = parts[0], attempt = parts[1], total = parts[2];
      if (state === "usb_resetting") return this.$t("Resetting USB connection (software disconnect/reconnect)...");
      if (state === "usb_reset_failed") return this.$t("USB reset failed: UPS USB device not found. Check the cable connection.");
      if (state === "checking") return this.$t("Checking UPS connection...");
      if (state === "retrying") return this.$t("Reconnection attempt in progress... (%s/%s)").format(attempt, total);
      if (state === "connected") return this.$t("UPS connected (attempt %s of %s).").format(attempt, total);
      if (state === "failed") return this.$t("UPS still not reachable after %s of %s attempts. Some drivers (e.g. Riello) may need another Apply & Restart, or a higher retry count in the configuration.").format(attempt, total);
      return "";
    },
    overallStatus() {
      const s = this.installStatus;
      if (!s.config_present)
        return { level:"unknown", label:this.$t("Not configured"), hint:this.$t("Configure the driver, server and monitor sections below to get started.") };
      if (!s.packages_installed || !s.driver_pkg_installed)
        return { level:"error", label:this.$t("Not installed"), hint:this.$t("NUT packages are missing. Use the checklist above to install them.") };
      if (!s.nut_conf_generated || !s.service_running)
        return { level:"warning", label:this.$t("Installed, not running"), hint:this.$t("Packages installed but service is not active yet. Click Apply & Restart NUT.") };
      return { level:"ok", label:this.$t("Active"), hint:this.$t("NUT is installed, configured and running.") };
    },
    tabs() {
      const ready = !!this.installStatus.service_running;
      return [
        { id:"dashboard", label:this.$t("Dashboard"), disabled: !ready },
        { id:"commands",  label:this.$t("Commands"),  disabled: !ready },
        { id:"webhooks",  label:this.$t("Webhooks"),  disabled: !ready },
        { id:"status",    label:this.$t("Status"),    disabled: false },
        { id:"config",    label:this.$t("Configuration"), disabled: false },
        { id:"info",      label:this.$t("Info"),      disabled: false },
      ];
    },
    // ups.status e' un elenco di token separati da spazio, non un singolo valore (confermato
    // su networkupstools.org/docs/developer-guide.chunked/new-drivers.html#_status_data: "a
    // space separated list", piu' token possono comparire insieme, es. "OB LB" = in batteria
    // E batteria scarica). La revisione precedente usava indexOf su tutta la stringa (rotto
    // se il token cercato non era il primo della lista, es. "CHRG OL" non veniva riconosciuto
    // come OL) - corretto qui splittando sugli spazi e cercando il token esatto, con un ordine
    // di priorita' esplicito tra i token documentati quando ne compare piu' di uno insieme.
    statusTokens() {
      const st = (this.upsData && this.upsData["ups.status"]) || "";
      return st.split(/\s+/).filter(Boolean);
    },
    // Ordine di priorita' (dal piu' al meno critico), basato sulla semantica descritta nella
    // pagina: FSD (spegnimento forzato imminente) e' il caso estremo che la doc dice essere
    // usato SOLO quando "OB LB" non si applica, quindi viene prima di tutto; OB+LB insieme
    // (o LB da solo, raro ma possibile) segue; RB (batteria da sostituire) e' comunque un
    // guasto hardware; OB da solo (rete assente ma batteria ancora carica) e' un warning, non
    // un errore; OVER/BYPASS sono condizioni anomale ma non immediatamente distruttive; CAL
    // e' una calibrazione volontaria; TRIM/BOOST sono normale regolazione di tensione in
    // ingresso, non un problema; OL/OFF sono stati "a riposo" noti.
    statusMatch() {
      const t = this.statusTokens;
      if (!t.length) return null;
      const order = [
        ["FSD",     "error",   "Forced Shutdown"],
        ["LB",      "error",   "Low Battery"],
        ["RB",      "error",   "Replace Battery"],
        ["OB",      "warning", "On Battery"],
        ["OVER",    "warning", "Overloaded"],
        ["BYPASS",  "warning", "Bypass Active"],
        ["CAL",     "warning", "Calibrating"],
        ["TRIM",    "ok",      "Trimming Voltage"],
        ["BOOST",   "ok",      "Boosting Voltage"],
        ["OL",      "ok",      "Online"],
        ["OFF",     "warning", "Offline"],
      ];
      for (const [token, level, label] of order) {
        if (t.indexOf(token) !== -1) return { level, label };
      }
      // Token non riconosciuto (es. WAIT, ALARM, o uno specifico di un driver): la doc dice
      // esplicitamente che i client possono ignorare i token che non conoscono senza errori -
      // mostriamo comunque la lista grezza invece di nasconderla, ma senza pretendere di
      // classificarne la gravita'.
      return { level: "warning", raw: t.join(" ") };
    },
    statusLevel() {
      return this.statusMatch ? this.statusMatch.level : "unknown";
    },
    statusLabel() {
      const m = this.statusMatch;
      if (!m) return this.$t("Unknown");
      return m.label ? this.$t(m.label) : m.raw;
    },
    gaugeStyle() {
      // Colori via CSS var(--theme-*) invece di hex fissi: var() funziona anche dentro
      // style="" inline (si risolve sull'elemento esattamente come in un foglio di stile
      // esterno), quindi il gauge resta coerente col tema chiaro/scuro di VUCI senza bisogno
      // di rilevare il tema qui in JS. Fallback hex (tema chiaro) per sicurezza.
      const pct = Math.max(0, Math.min(100, parseFloat(this.upsVal("battery.charge") || 0)));
      const low = parseFloat(this.upsVal("battery.charge.low") || 10);
      const warn = parseFloat(this.upsVal("battery.charge.warning") || 50);
      let color = "var(--theme-text-success, #499c6c)";
      if (pct <= low) color = "var(--theme-text-danger, #dd4b39)";
      else if (pct <= warn) color = "var(--theme-text-warning, #d97706)";
      const deg = pct * 3.6;
      const track = "var(--theme-border-subtle, #e2e7ee)";
      return { background: `conic-gradient(${color} ${deg}deg, ${track} ${deg}deg)` };
    },
  },
  methods: {
    parseUpsc(raw) {
      const out = {};
      (raw || "").split("\n").forEach(line => {
        const idx = line.indexOf(":");
        if (idx === -1) return;
        out[line.slice(0, idx).trim()] = line.slice(idx + 1).trim();
      });
      return out;
    },
    // Driver NUT diversi usano nomi di variabile diversi per lo stesso concetto (es.
    // device.* vs il piu' vecchio ups.* per mfr/model/serial - il developer guide ufficiale
    // di NUT, apas02.html, conferma che sono un duplicato in fase di transizione, non due
    // dati diversi) - confermato dall'utente collegando una seconda UPS di marca diversa
    // (riello_usb) con nomi differenti dal driver APC. Qui proviamo in ordine ogni alias
    // CONFERMATO equivalente per quel dato e restituiamo il primo valore presente, cosi' la
    // Dashboard resta coerente a prescindere dal driver/marca. ATTENZIONE: non tutti i campi
    // "simili" sono alias veri - "battery.capacity" (Ah, targa della batteria) NON e' un
    // alias di "battery.charge" (%, carica attuale) nonostante il nome somigliante, sono
    // due grandezze diverse (bug di una revisione precedente, corretto dopo aver controllato
    // apas02.html: il driver riello_usb semplicemente non riporta nessuna percentuale di
    // carica, quindi li' il gauge mostra "-" a ragione, non va forzato con un altro numero).
    upsVal(...keys) {
      if (!this.upsData) return null;
      for (const k of keys) {
        const v = this.upsData[k];
        if (v !== undefined && v !== null && v !== "") return v;
      }
      return null;
    },
    formatRuntime(seconds) {
      const n = parseInt(seconds, 10);
      if (!n && n !== 0) return "-";
      const m = Math.floor(n / 60);
      return m >= 60 ? `${Math.floor(m/60)}h ${m%60}m` : `${m}m`;
    },
    async refreshStatus() {
      this.$spin();
      try {
        const r = await this.$axios.get("/api/nut_manager_f/status");
        const p = r && r.data ? r.data : {};
        if (p.connected) { this.statusText = p.raw; this.upsData = this.parseUpsc(p.raw); }
        else { this.statusText = this.$t("UPS not reachable (service not running or not configured yet)"); this.upsData = null; }
      } catch { this.statusText = this.$t("Failed to get status"); this.upsData = null; }
      finally { this.$spin(false); }
    },
    // rev.1.0.74: come upsData/refreshStatus ma per i dati "Router"/"SIM" usati nei webhook
    // (vedi NutManager:GET_TYPE_router_fields/GET_TYPE_sim_fields in function_nut_manager.lua -
    // a differenza di status/install/webhooks li' il valore torna gia' come oggetto piatto
    // chiave:valore, non una stringa JSON da fare JSON.parse).
    async loadRouterFields() {
      try {
        const r = await this.$axios.get("/api/nut_manager_f/router_fields");
        this.routerData = (r && r.data) ? r.data : {};
      } catch { this.routerData = null; }
    },
    async loadSimFields() {
      try {
        const r = await this.$axios.get("/api/nut_manager_f/sim_fields");
        this.simData = (r && r.data) ? r.data : {};
      } catch { this.simData = null; }
    },
    async loadInstallStatus() {
      try {
        const r = await this.$axios.get("/api/nut_manager_f/install");
        const p = r && r.data ? r.data : {};
        this.installStatus = JSON.parse(p.status_json);
        // rev.1.0.72/73: finche' il provisioning automatico al boot e' ancora in corso
        // (boot_starting) OPPURE il ciclo di retry in background lanciato da "Apply & Restart
        // NUT" sta ancora verificando/riprovando la connessione (retry_status "checking" o
        // "retrying"), ricontrolliamo da soli ogni 5s invece di lasciare l'utente fermo su un
        // messaggio "in corso" - si ferma da solo appena il servizio risulta avviato/connesso o
        // i tentativi sono esauriti.
        const rs = this.installStatus.retry_status || "";
        const stillWorking = this.installStatus.boot_starting || rs.indexOf("checking") === 0 || rs.indexOf("retrying") === 0 || rs.indexOf("usb_resetting") === 0;
        if (stillWorking) {
          clearTimeout(this._bootStartingTimer);
          this._bootStartingTimer = setTimeout(() => { this.loadInstallStatus(); this.refreshStatus(); }, 5000);
        }
      } catch { /* silenzioso */ }
    },
    async loadDrivers() {
      this.driversLoading = true;
      try {
        const r = await this.$axios.get("/api/nut_manager_f/drivers");
        const p = r && r.data ? r.data : {};
        const list = JSON.parse(p.drivers_json);
        this.driverOptions = list.map(pkg => { const bare = pkg.replace(/^nut-driver-/,""); return [bare,bare]; });
        // Placeholder vuoto in testa: senza questo, se il valore UCI e' "" (nessun driver
        // ancora salvato) il <select> mostra comunque visivamente la prima voce reale della
        // lista (comportamento HTML nativo), dando l'illusione che un driver sia gia'
        // selezionato quando in realta' il modello resta "" finche' non scegli esplicitamente
        // un'opzione.
        this.driverOptions.unshift(["", this.$t("-- Select a driver --")]);
        if (!list.length) this.$message.warning(this.$t("No NUT driver packages found. Check internet connection."));
      } catch { this.$message.error(this.$t("Failed to scan available drivers")); }
      finally { this.driversLoading = false; }
    },
    async loadCommands() {
      this.commandsLoading = true;
      try {
        const r = await this.$axios.get("/api/nut_manager_f/commands");
        const p = r && r.data ? r.data : {};
        this.commands = JSON.parse(p.commands_json || "[]");
      } catch { this.commands = []; }
      finally { this.commandsLoading = false; }
    },
    async execCommand(cmd) {
      this.executingCommand = cmd; this.commandResult = "";
      try {
        const r = await this.$axios.post("/api/nut_manager_f/actions/exec_command", { data:{ command: cmd } });
        const p = r && r.data ? r.data : {};
        this.commandResult = p.detail || "";
        if (p.success) this.$message.success(this.$t("Command executed: %s").format(cmd));
        else this.$message.error(this.$t("Command failed: %s").format(cmd));
      } catch { this.$message.error(this.$t("Unexpected error executing command")); }
      finally { this.executingCommand = ""; }
    },
    async loadWebhooks() {
      this.webhooksLoading = true;
      try {
        const r = await this.$axios.get("/api/nut_manager_f/webhooks");
        const p = r && r.data ? r.data : {};
        this.webhooks = JSON.parse(p.webhooks_json || "[]");
      } catch { this.webhooks = []; }
      finally { this.webhooksLoading = false; }
    },
    // Costruisce le righe checkbox "Values to send" a partire dalle chiavi attualmente
    // disponibili in "sourceMap" (this.upsData / this.routerData / this.simData) unite a
    // quelle gia' selezionate in precedenza su questo webhook (anche se la fonte in questo
    // momento non le riporta piu', es. UPS/SIM momentaneamente irraggiungibili - non vogliamo
    // perdere in silenzio una selezione gia' fatta dall'utente).
    // rev.1.0.74: generalizzata per accettare qualunque fonte (prima era legata solo a
    // this.upsData) - "selectedMap" ora contiene SOLO le chiavi di competenza di questo
    // gruppo (gia' filtrate in newWebhook/editWebhook).
    buildFieldRows(sourceMap, selectedMap) {
      const keys = new Set(Object.keys(sourceMap || {}));
      Object.keys(selectedMap).forEach(k => keys.add(k));
      return Array.from(keys).sort().map(k => ({
        key: k,
        checked: Object.prototype.hasOwnProperty.call(selectedMap, k),
        outname: selectedMap[k] || "",
      }));
    },
    parseFieldsString(fields) {
      const map = {};
      (fields || "").split(",").map(s => s.trim()).filter(Boolean).forEach(pair => {
        const idx = pair.indexOf("=");
        const key = idx === -1 ? pair : pair.slice(0, idx).trim();
        const outname = idx === -1 ? "" : pair.slice(idx + 1).trim();
        if (key) map[key] = outname;
      });
      return map;
    },
    // rev.1.0.74: le chiavi "router.*"/"sim.*" distinguono il gruppo di appartenenza - tutto il
    // resto (compatibilita' con i webhook salvati prima di questa versione, che hanno solo
    // chiavi NUT senza prefisso) finisce nel gruppo UPS.
    splitFieldsByGroup(map) {
      const groups = { ups: {}, router: {}, sim: {} };
      Object.keys(map).forEach(k => {
        if (k.indexOf("router.") === 0) groups.router[k] = map[k];
        else if (k.indexOf("sim.") === 0) groups.sim[k] = map[k];
        else groups.ups[k] = map[k];
      });
      return groups;
    },
    async newWebhook() {
      await Promise.all([this.refreshStatus(), this.loadRouterFields(), this.loadSimFields()]);
      this.editingWebhook = {
        id: "", name: "", url: "", enabled: true, trigger_mode: "time",
        interval_value: 15, interval_unit: "minutes", eventsArr: [],
        signal_threshold: 10, datalimit_mb: 1024, datalimit_period: "month",
        fieldRowsUps: this.buildFieldRows(this.upsData, {}),
        fieldRowsRouter: this.buildFieldRows(this.routerData, {}),
        fieldRowsSim: this.buildFieldRows(this.simData, {}),
      };
    },
    async editWebhook(wh) {
      await Promise.all([this.refreshStatus(), this.loadRouterFields(), this.loadSimFields()]);
      const groups = this.splitFieldsByGroup(this.parseFieldsString(wh.fields));
      this.editingWebhook = {
        id: wh.id, name: wh.name || "", url: wh.url || "", enabled: wh.enabled !== "0",
        trigger_mode: wh.trigger_mode || "time",
        interval_value: parseInt(wh.interval_value, 10) || 15, interval_unit: wh.interval_unit || "minutes",
        eventsArr: (wh.events || "").split(",").map(s => s.trim()).filter(Boolean),
        signal_threshold: parseInt(wh.signal_threshold, 10) || 10,
        datalimit_mb: parseInt(wh.datalimit_mb, 10) || 0,
        datalimit_period: wh.datalimit_period || "month",
        fieldRowsUps: this.buildFieldRows(this.upsData, groups.ups),
        fieldRowsRouter: this.buildFieldRows(this.routerData, groups.router),
        fieldRowsSim: this.buildFieldRows(this.simData, groups.sim),
      };
    },
    cancelEditWebhook() { this.editingWebhook = null; },
    async saveWebhook() {
      const w = this.editingWebhook;
      if (!w.name || !w.url) { this.$message.warning(this.$t("Name and URL are required")); return; }
      this.savingWebhook = true;
      try {
        const fieldsStr = [...w.fieldRowsUps, ...w.fieldRowsRouter, ...w.fieldRowsSim]
          .filter(row => row.checked)
          .map(row => row.outname && row.outname !== row.key ? `${row.key}=${row.outname}` : row.key)
          .join(",");
        const r = await this.$axios.post("/api/nut_manager_f/actions/save_webhook", { data: {
          id: w.id || "", name: w.name, url: w.url, enabled: w.enabled ? "1" : "0",
          trigger_mode: w.trigger_mode, interval_value: String(w.interval_value || 15),
          interval_unit: w.interval_unit, events: w.eventsArr.join(","), fields: fieldsStr,
          signal_threshold: String(w.signal_threshold || 10),
          datalimit_mb: String(w.datalimit_mb || 0), datalimit_period: w.datalimit_period || "month",
        }});
        const p = r && r.data ? r.data : {};
        if (p.success) {
          this.$message.success(this.$t("Webhook saved"));
          this.editingWebhook = null;
          await this.loadWebhooks();
        } else {
          this.$message.error(this.$t("Save failed: %s").format(p.detail || ""));
        }
      } catch { this.$message.error(this.$t("Unexpected error saving webhook")); }
      finally { this.savingWebhook = false; }
    },
    async deleteWebhook(id) {
      this.deletingWebhookId = id;
      try {
        const r = await this.$axios.post("/api/nut_manager_f/actions/delete_webhook", { data:{ id } });
        const p = r && r.data ? r.data : {};
        if (p.success) { this.$message.success(this.$t("Webhook deleted")); await this.loadWebhooks(); }
        else this.$message.error(this.$t("Delete failed"));
      } catch { this.$message.error(this.$t("Unexpected error deleting webhook")); }
      finally { this.deletingWebhookId = ""; }
    },
    async toggleWebhook(wh) {
      this.togglingWebhookId = wh.id;
      const newEnabled = wh.enabled === "0" ? "1" : "0";
      try {
        const r = await this.$axios.post("/api/nut_manager_f/actions/toggle_webhook", { data:{ id: wh.id, enabled: newEnabled } });
        const p = r && r.data ? r.data : {};
        if (p.success) await this.loadWebhooks();
        else this.$message.error(this.$t("Toggle failed"));
      } catch { this.$message.error(this.$t("Unexpected error toggling webhook")); }
      finally { this.togglingWebhookId = ""; }
    },
    formatLastSend(ts) {
      const n = parseInt(ts, 10);
      if (!n) return "-";
      return new Date(n * 1000).toLocaleString();
    },
    async restoreInstall() {
      this.restoring = true; this.restoreMessage = "";
      try {
        const r = await this.$axios.post("/api/nut_manager_f/actions/restore_install", { data:{} });
        const p = r && r.data ? r.data : {};
        if (p.success) { this.restoreMessage = this.$t("Restore completed successfully."); this.$message.success(this.restoreMessage); await this.loadInstallStatus(); await this.refreshStatus(); }
        else { this.restoreMessage = this.$t("Restore failed: %s").format(p.detail||""); this.$message.error(this.restoreMessage); }
      } catch { this.$message.error(this.$t("Unexpected error during restore")); }
      finally { this.restoring = false; }
    },
    async applyConfig() {
      this.applying = true; this.applyMessage = "";
      try {
        const r = await this.$axios.post("/api/nut_manager_f/actions/apply_config", { data:{} });
        const p = r && r.data ? r.data : {};
        if (p.success) {
          // rev.1.0.73: la chiamata torna subito (il ciclo di retry gira in background sul
          // router - vedi nut-manager-apply.sh), quindi p.detail e' solo il messaggio
          // immediato; l'esito dei tentativi arriva via polling in retryStatusText.
          this.applyMessage = p.detail ? p.detail : this.$t("Configuration applied and NUT restarted.");
          this.$message.success(this.$t("Configuration applied and NUT restarted."));
          await this.refreshStatus(); await this.loadInstallStatus(); await this.loadCommands(); await this.loadWebhooks();
        }
        else { this.applyMessage = this.$t("Apply failed: %s").format(p.detail||""); this.$message.error(this.applyMessage); }
      } catch { this.$message.error(this.$t("Unexpected error while applying configuration")); }
      finally { this.applying = false; }
    },
    // rev.1.0.78: richiesto dall'utente - il driver riello_usb a volte si blocca (bug noto
    // upstream networkupstools/nut#2159) in un modo che un semplice "Apply & Restart NUT" non
    // risolve, ma scollegare/ricollegare fisicamente il cavo USB si'. Conferma prima di
    // procedere: l'operazione ferma brevemente il monitoraggio UPS (pochi secondi).
    confirmUsbReset() {
      // "$confirm" (Element MessageBox) non e' mai usato altrove in questo progetto (nemmeno
      // per azioni distruttive come eliminare un webhook) - non verificato come disponibile in
      // questo framework VUCI. Usiamo window.confirm nativo, sempre disponibile in qualunque
      // browser, per non rischiare un bottone che non risponde al click.
      if (window.confirm(this.$t("This will briefly disconnect and reconnect the UPS USB device (equivalent to unplugging the cable) and restart the NUT services. Monitoring will be unavailable for a few seconds. Continue?"))) {
        this.usbReset();
      }
    },
    async usbReset() {
      this.usbResetting = true; this.usbResetMessage = "";
      try {
        const r = await this.$axios.post("/api/nut_manager_f/actions/usb_reset", { data:{} });
        const p = r && r.data ? r.data : {};
        if (p.success) {
          // come apply_config, torna subito: il reset vero e il successivo riavvio dei servizi
          // girano in background sul router - l'esito arriva via polling in retryStatusText.
          this.usbResetMessage = p.detail ? p.detail : this.$t("USB reset started.");
          this.$message.success(this.$t("USB reset started, services will restart automatically."));
          await this.loadInstallStatus();
        }
        else { this.usbResetMessage = this.$t("USB reset failed: %s").format(p.detail||""); this.$message.error(this.usbResetMessage); }
      } catch { this.$message.error(this.$t("Unexpected error during USB reset")); }
      finally { this.usbResetting = false; }
    },
    async installDriver() {
      if (!this.installStatus.driver_saved) { this.$message.warning(this.$t("Select and save a driver first")); return; }
      this.installingDriver = true;
      try {
        const r = await this.$axios.post("/api/nut_manager_f/actions/install_driver", { data:{ driver_pkg: this.installStatus.driver_saved } });
        const p = r && r.data ? r.data : {};
        if (p.success) { this.$message.success(this.$t("Packages installed")); await this.loadInstallStatus(); }
        else this.$message.error(this.$t("Installation failed: %s").format(p.detail||""));
      } catch { this.$message.error(this.$t("Unexpected error during installation")); }
      finally { this.installingDriver = false; }
    },
    async fixAcl() {
      this.fixingAcl = true;
      try {
        const r = await this.$axios.post("/api/nut_manager_f/actions/fix_acl", { data:{} });
        const p = r && r.data ? r.data : {};
        if (p.success) { this.$message.success(this.$t("Permissions fixed")); await this.loadInstallStatus(); }
        else this.$message.error(this.$t("Failed to fix permissions: %s").format(p.detail||""));
      } catch { this.$message.error(this.$t("Unexpected error while fixing permissions")); }
      finally { this.fixingAcl = false; }
    },
  },
  mounted() {
    // STORIA DEL BUG CSS (rev.35 -> rev.39, vedi anche vite.config.js e compile-vuci-app.sh):
    // - rev.35: diagnosi "style.css compilato non servito" -> fix: iniettare il CSS via JS in
    //   document.head. Nessun cambiamento visivo.
    // - rev.36: ipotesi Shadow DOM -> fix: iniettare anche nella vera root del componente via
    //   getRootNode(). Confermato via console: NON e' uno ShadowRoot - ipotesi sbagliata (ma
    //   "document.styleSheets" mostrava comunque il nostro <style> sparito da <head>).
    // - rev.37: spostato il <style> dentro this.$el invece che in <head>. L'utente ha pero'
    //   ricevuto dal BROWSER STESSO l'errore reale: la Content-Security-Policy della pagina
    //   blocca ESPLICITAMENTE qualunque <style>/style="" inline non corrispondente a un hash
    //   prefissato ("style-src ... 'self', nessun unsafe-inline"). Spiega tutti i tentativi
    //   precedenti in un colpo solo: qualunque iniezione CSS *inline* via JS era condannata a
    //   essere bloccata dal browser a prescindere da dove la mettessimo.
    // - rev.38: la CSP permette pero' 'self' per un foglio di stile ESTERNO caricato con un
    //   normale <link>. Sistemato vite.config.js (deleteOriginalAssets:false) perche' il
    //   pacchetto spedisse anche lo style.css non compresso, e tornato a <style scoped> "normale".
    //   L'utente ha pero' confermato via tab Network: VUCI non richiede MAI un file CSS per
    //   questa view - solo il bundle JS (tre sole richieste CSS viste: le due del brand e
    //   quella del bundle principale dell'app, nessuna per il nostro plugin). Quindi anche con
    //   il file disponibile sul server, non viene mai collegato da nessuno.
    // - rev.39 (fix): leggendo compile-vuci-app.sh (compute_md5_prefix/build_plugin), il file
    //   CSS della view viene salvato con LO STESSO nome/hash del bundle JS (solo estensione
    //   diversa: "NomeView_HASH.js" e "NomeView_HASH.css"). Colleghiamo quindi noi stessi un
    //   <link rel="stylesheet"> calcolando il suo URL da "import.meta.url" (l'URL del modulo
    //   JS di QUESTO componente, gia' caricato con successo) - senza dover indovinare percorsi.
    //   Il <link> lo mettiamo dentro this.$el, non in document.head, per lo stesso motivo del
    //   rev.37 (qualcosa ripulisce <head> ad ogni navigazione cancellando nodi non suoi).
    try {
      let cssHref = import.meta.url;
      cssHref = cssHref.replace(/\.gz(\?.*)?$/, "$1");       // rimuove ".gz" finale se presente
      cssHref = cssHref.replace(/\.m?js(\?.*)?$/, ".css$1"); // stessa base, estensione css
      // eslint-disable-next-line no-console
      console.log("[nut-manager] import.meta.url:", import.meta.url, "-> css href calcolato:", cssHref);
      if (cssHref !== import.meta.url) {
        const link = document.createElement("link");
        link.rel = "stylesheet";
        link.href = cssHref;
        link.onload = () => console.log("[nut-manager] CSS caricato correttamente:", cssHref); // eslint-disable-line no-console
        link.onerror = () => console.log("[nut-manager] ERRORE caricamento CSS:", cssHref); // eslint-disable-line no-console
        this.$el.insertBefore(link, this.$el.firstChild);
      }
    } catch (e) { /* se fallisce, il resto della pagina deve comunque funzionare */ }
    // rev.1.0.74: scheda di apertura decisa a runtime - Dashboard se tutto e' a posto
    // (overallStatus "ok"), Configuration altrimenti, cosi' chi apre la pagina con un problema
    // in corso finisce dritto dove puo' risolverlo invece che sulla scheda Stato.
    this.loadInstallStatus().then(() => {
      if (!this._initialTabDecided) {
        this._initialTabDecided = true;
        this.activeTab = (this.overallStatus.level === "ok") ? "dashboard" : "config";
      }
    });
    this.refreshStatus(); this.loadDrivers(); this.loadCommands(); this.loadWebhooks();
    // vuci-form non espone nessun evento/callback "dopo il salvataggio" (Teltonika non
    // documenta questa API e il suo R&D ha rifiutato di condividerla sul forum).
    // Intercettiamo quindi il click sul bottone nativo "Save & Apply" tramite il suo
    // test-id (stabile, indipendente dalla lingua) e ricarichiamo checklist/stato dopo
    // un breve ritardo, il tempo che la PUT reale (asincrona, fuori dal nostro controllo)
    // completi lato server.
    this._onSaveApplyClick = (e) => {
      if (e.target && e.target.closest && e.target.closest('[test-id="button-saveandapply"]')) {
        setTimeout(async () => {
          await this.loadInstallStatus();
          this.refreshStatus(); this.loadCommands(); this.loadWebhooks();
          // rev.1.0.70: se il salvataggio ha appena scritto un driver in UCI e il relativo
          // pacchetto (nut-driver-<nome>) non risulta ancora installato, lo installiamo da soli
          // subito dopo il Save & Apply nativo - l'utente non deve piu' scendere nella checklist
          // e cliccare "Install" a mano per questo passo. Nessun bisogno di disinstallare un
          // driver scelto in precedenza: nut-manager-install.sh installa solo quello nuovo,
          // senza toccare eventuali pacchetti nut-driver-* residui di una scelta precedente.
          if (this.installStatus.driver_saved && !this.installStatus.driver_pkg_installed && !this.installingDriver) {
            await this.installDriver();
          }
        }, 1200);
      }
    };
    this.$el.addEventListener('click', this._onSaveApplyClick, true);
  },
  beforeUnmount() {
    if (this._onSaveApplyClick) this.$el.removeEventListener('click', this._onSaveApplyClick, true);
    clearTimeout(this._bootStartingTimer);
  },
};
</script>

<style scoped>
/* Palette allineata ai veri design token Teltonika (letti da /brand/colors.css e
   /brand/tokens.css forniti dall'utente): usiamo le CSS variable --theme-* invece di hex
   fissi, cosi' chiaro/scuro si allineano automaticamente a quelli del resto di VUCI senza
   bisogno di regole separate per html.dark - i valori delle variabili gia' cambiano da soli.
   Un fallback hex (mutuato dal tema chiaro) resta solo per sicurezza su firmware/versioni che
   non definissero quella variabile. */

.nut-section {
  border:1px solid var(--theme-border-subtle, #f1f4f8);
  border-radius:6px;
  padding:16px;
  margin-bottom:16px;
  background:var(--theme-bg-surface, white);
  color:var(--theme-text-base, #20293a);
}
.nut-section__title {
  margin:0 0 14px;
  font-size:15px;
  font-weight:600;
  padding-bottom:10px;
  border-bottom:1px solid var(--theme-border-subtle, #f1f4f8);
}

.status-badge { display:inline-block; padding:4px 12px; border-radius:4px; font-weight:bold; }
.status-badge--ok      { background:var(--theme-bg-success-subtle, #d9f3e4); color:var(--theme-text-success, #499c6c); }
.status-badge--warning { background:var(--theme-bg-warning-subtle, #fffbeb); color:var(--theme-text-warning, #d97706); }
.status-badge--error   { background:var(--theme-bg-danger-subtle, #fef3f2);  color:var(--theme-text-danger, #dd4b39); }
.status-badge--unknown { background:var(--theme-bg-secondary-subtle, #f7f9fb); color:var(--theme-text-secondary, #4a5567); }
.nut-hint { color:var(--theme-text-secondary, #8a98a8); font-style:italic; margin-top:6px; }
.nut-checklist { list-style:none; padding:0; margin:0; }
.nut-checklist li { display:flex; justify-content:space-between; align-items:center; padding:6px 0; border-bottom:1px solid var(--theme-border-subtle, #f1f4f8); }
.nut-checklist li:last-child { border-bottom:none; }

.nut-tabs { display:flex; gap:4px; border-bottom:1px solid var(--theme-border-base, #e2e7ee); margin:8px 8px 16px; flex-wrap:wrap; }
.nut-tab {
  background:none; border:none; border-bottom:2px solid transparent; cursor:pointer;
  padding:8px 14px; font-size:14px; color:var(--theme-text-subtle, #677488);
}
.nut-tab--active { color:var(--theme-text-primary, #003fb4); border-bottom-color:var(--theme-border-primary-strong, #0061fc); font-weight:bold; }
.nut-tab--disabled { color:var(--theme-border-strong, #96a2b5); cursor:not-allowed; }

.nut-gauge-row { display:flex; align-items:center; gap:24px; flex-wrap:wrap; margin-bottom:16px; }
.nut-gauge { text-align:center; }
.nut-gauge__ring {
  width:110px; height:110px; border-radius:50%; display:flex; align-items:center; justify-content:center;
  position:relative;
}
.nut-gauge__ring::before {
  /* stesso colore dello sfondo della card (.nut-section), per dare l'effetto "ciambella" */
  content:""; position:absolute; width:86px; height:86px; border-radius:50%;
  background:var(--theme-bg-surface, white);
}
.nut-gauge__value { position:relative; font-size:20px; font-weight:bold; color:var(--theme-text-base, #20293a); }
.nut-gauge__unit { font-size:12px; font-weight:normal; }
.nut-gauge__label { margin-top:6px; font-size:12px; color:var(--theme-text-subtle, #677488); }
.nut-status-pill { padding:6px 16px; border-radius:16px; font-weight:bold; }
.nut-status-pill--ok      { background:var(--theme-bg-success-subtle, #d9f3e4); color:var(--theme-text-success, #499c6c); }
.nut-status-pill--warning { background:var(--theme-bg-warning-subtle, #fffbeb); color:var(--theme-text-warning, #d97706); }
.nut-status-pill--error   { background:var(--theme-bg-danger-subtle, #fef3f2);  color:var(--theme-text-danger, #dd4b39); }
.nut-status-pill--unknown { background:var(--theme-bg-secondary-subtle, #f7f9fb); color:var(--theme-text-secondary, #4a5567); }

.nut-info-grid { display:grid; grid-template-columns:repeat(auto-fill, minmax(220px,1fr)); gap:10px 20px; }
.nut-info-item { display:flex; justify-content:space-between; border-bottom:1px solid var(--theme-border-subtle, #f1f4f8); padding:4px 0; }
.nut-info-item span { color:var(--theme-text-subtle, #677488); font-size:13px; }

.nut-webhook-form label {
  display:block; margin-bottom:14px; font-size:13px; font-weight:600;
  color:var(--theme-text-subtle, #677488);
}
.nut-webhook-form input[type="text"],
.nut-webhook-form input[type="number"],
.nut-webhook-form select,
.nut-webhook-form textarea {
  display:block; width:100%; max-width:420px; margin-top:5px; padding:7px 9px;
  font-weight:normal; font-size:14px;
  border:1px solid var(--theme-border-base, #e2e7ee); border-radius:4px;
  background:var(--theme-bg-page, white); color:var(--theme-text-base, #20293a);
}
.nut-webhook-form textarea { max-width:420px; font-family:inherit; resize:vertical; }
.nut-webhook-form__inline { display:flex; gap:8px; align-items:center; margin-top:5px; }
.nut-webhook-form__inline select, .nut-webhook-form__inline input { margin-top:0; width:auto; }
.nut-webhook-form__checkbox { display:inline-flex; align-items:center; font-weight:normal; }
.nut-webhook-form__checkbox input { margin-right:6px; }
.nut-webhook-form__checkbox--inline { margin-right:16px; }

.nut-webhook-table { width:100%; border-collapse:collapse; }
.nut-webhook-table th {
  text-align:left; font-size:12px; font-weight:600; color:var(--theme-text-subtle, #677488);
  padding:6px 8px; border-bottom:1px solid var(--theme-border-subtle, #f1f4f8);
}
.nut-webhook-table td {
  padding:8px; border-bottom:1px solid var(--theme-border-subtle, #f1f4f8); vertical-align:top;
  font-size:13px;
}
.nut-webhook-table__url { font-size:12px; color:var(--theme-text-subtle, #677488); word-break:break-all; }
.nut-webhook-table__actions { white-space:nowrap; text-align:right; }
.nut-icon-btn {
  display:inline-flex; align-items:center; justify-content:center;
  width:30px; height:30px; margin-left:4px; padding:0;
  border:1px solid var(--theme-border-base, #e2e7ee); border-radius:4px;
  background:var(--theme-bg-page, white); color:var(--theme-text-base, #20293a);
  font-size:14px; line-height:1; cursor:pointer;
}
.nut-icon-btn:hover { background:var(--theme-bg-secondary-subtle, #f7f9fb); }
.nut-icon-btn:disabled { opacity:0.5; cursor:not-allowed; }
.nut-icon-btn--danger { color:var(--theme-text-danger, #dd4b39); }
.nut-lastsend--ok { color:var(--theme-text-success, #499c6c); font-weight:bold; }
.nut-lastsend--error { color:var(--theme-text-danger, #dd4b39); font-weight:bold; }

.nut-webhook-fieldgroup { max-width:420px; margin-top:8px; }
.nut-webhook-fieldgroup summary { cursor:pointer; font-weight:bold; font-size:13px; padding:4px 0; }
.nut-webhook-fields {
  max-width:420px; max-height:260px; overflow-y:auto; margin-top:5px; padding:8px 10px;
  border:1px solid var(--theme-border-base, #e2e7ee); border-radius:4px;
  background:var(--theme-bg-page, white);
}
.nut-webhook-fields__row { display:flex; align-items:center; justify-content:space-between; padding:3px 0; gap:10px; }
.nut-webhook-fields__row .nut-webhook-form__checkbox { margin-bottom:0; flex:1; font-size:13px; }
.nut-webhook-fields__row input[type="text"] { width:140px; max-width:140px; margin-top:0; }
</style>
