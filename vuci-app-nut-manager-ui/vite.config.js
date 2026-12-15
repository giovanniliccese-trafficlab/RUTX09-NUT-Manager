import { defineConfig, loadEnv } from 'vite'
import vue from '@vitejs/plugin-vue'
import { viteExternalsPlugin } from 'vite-plugin-externals'
import { compression } from 'vite-plugin-compression2'
export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, process.cwd(), '')
  return {
    // deleteOriginalAssets:false (era true): con "true" il file style.css non compresso
    // veniva cancellato subito dopo la generazione del .gz, lasciando SOLO style.css.gz nel
    // pacchetto finale. Il CSP della pagina (confermato dall'utente via browser:
    // "style-src ... 'self'", NESSUN 'unsafe-inline') blocca qualunque <style>/style="" messo
    // li' da JS (sia il CSS compilato che un eventuale fallback iniettato a runtime), quindi
    // l'unico modo che il CSS venga davvero applicato e' che VUCI lo colleghi con un normale
    // <link rel="stylesheet" href="...css"> dallo stesso dominio (permesso da 'self') - ma
    // questo richiede che un file .css NON compresso esista davvero nel pacchetto. Con questo
    // fix il JS resta comunque disponibile anche come .js.gz (gia' funzionante), ma il CSS ora
    // viene spedito anche in chiaro.
    plugins: [vue({ isProduction: true }), viteExternalsPlugin({ vue: 'Vue' }), compression({ deleteOriginalAssets: false })],
    define: { 'process.env.NODE_ENV': '"production"' },
    build: {
      cssCodeSplit: false,
      lib: { entry: env.VITE_PLUGIN_ENTRY, fileName: env.VITE_PLUGIN_FILENAME, formats: ['es'] },
      rollupOptions: { external: ['vue'], output: { globals: { vue: 'Vue' } } }
    }
  }
})
