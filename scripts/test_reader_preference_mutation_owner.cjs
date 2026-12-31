const fs = require('node:fs'), assert = require('node:assert/strict');
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript');
const root = require('node:path').resolve(__dirname, '..') + '/';
const { createRdbPort, createRdbModelLoader } = require('./user_data_rdb_fixture.cjs');
const rdb = createRdbPort();
const data = new Map(), published = [], appearance = { colorMode: -1 };
const model = 'entry/src/main/ets/model/';
const failCommit = () => rdb.failNextCommit('fixture_database_commit_failed');
const ReadingDirection = { LEFT_TO_RIGHT:'left_to_right', RIGHT_TO_LEFT:'right_to_left', WEBTOON:'webtoon' };
function evaluate(file, deps) {
 const exp={}; const source=fs.readFileSync(root+file,'utf8').replace(/@ObservedV2\s*|@Trace\s+/g,''); const out=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText;
 new Function('exports','require',out)(exp,n=>{if(n in deps)return deps[n];throw Error('unexpected import '+n)});return exp;
}
const activity = evaluate('entry/src/main/ets/model/BackupRestoreActivity.ets',{}).BackupRestoreActivity;
const display = evaluate('entry/src/main/ets/model/ReaderDisplaySettings.ets',{});
const modeState = evaluate('entry/src/main/ets/state/ReaderModeState.ets', {
 '../model/ReaderDisplaySettings':display, '@kit.ArkUI':{},
 '../model/ReaderWebtoonSettings':evaluate(model+'ReaderWebtoonSettings.ets',{})
});
const arkdata = {preferences:{async getPreferences(context){
  let row=data.get(context.filesDir);if(!row){row=new Map();data.set(context.filesDir,row)}
  return {async has(k){return row.has(k)}, async get(k,d){return row.has(k)?row.get(k):d}, async getAll(){return Object.fromEntries(row)}};
 }}};
arkdata.relationalStore = rdb.relationalStore;
const keyed = evaluate(model+'UserKeyedRecords.ets',{});
const localRows = evaluate(model+'LocalDataRows.ets',{});
const readerColumns = evaluate(model+'ReaderPreferenceColumns.ets',{'./LocalDataRows':localRows,'./ReaderDisplaySettings':display});
// A cold reopen needs a new module cache while retaining the same SQLite files.
const openDatabaseModule = () => createRdbModelLoader(ts, {
 '@kit.ArkData':arkdata, '@kit.CoreFileKit':{fileIo:fs}, '@kit.ArkTS':{}, '@kit.CryptoArchitectureKit':{},
})('model/UserDataDatabase');
const database = openDatabaseModule();
const updateReports = evaluate(model+'LibraryUpdateReportRows.ets',{'./LocalDataRows':localRows});
const preferenceRows = evaluate(model+'PreferenceColumnRows.ets',{'./UserDataDatabase':database,'./UserKeyedRecords':keyed,
 './LocalDataRows':localRows,'./LibraryUpdateReportRows':updateReports,'./ReaderPreferenceColumns':readerColumns});
const migrations = evaluate(model+'MigratedPreferenceRecords.ets',{'@kit.ArkData':arkdata,'./UserDataDatabase':database,'./UserKeyedRecords':keyed,
 './PreferenceColumnRows':preferenceRows,'./ReaderPreferenceColumns':readerColumns,
 '../sourceRuntime/SourceSubscriptionStorage':{SOURCE_INDEX_PREFERENCES:'koma_source_package_manager_v1'}});
const mod = evaluate('entry/src/main/ets/model/ReaderPreferencesStore.ets',{
 './ReaderManualCrop':evaluate(model+'ReaderManualCrop.ets',{
  '@reader-kit/core':require('../third_party/reader-kit/tests/load-core.cjs')('ReaderImageCrop')
 }),
 '../deviceSync/DeviceSyncSignals':evaluate('entry/src/main/ets/deviceSync/DeviceSyncSignals.ets',{}),
 './ImageBannerRules':evaluate('entry/src/main/ets/model/ImageBannerRules.ets',{
  './ImageProcessingPlugins':evaluate('entry/src/main/ets/model/ImageProcessingPlugins.ets',{})
 }),
 './ReaderDisplaySettings':display,
 './BackupRestoreActivity':{BackupRestoreActivity:activity}, '@kit.AbilityKit':{ConfigurationConstant:{ColorMode:{COLOR_MODE_DARK:0,COLOR_MODE_LIGHT:1,COLOR_MODE_NOT_SET:-1}}},
 './UserDataDatabase': database, './UserKeyedRecords': keyed, './MigratedPreferenceRecords': migrations,
 './ReaderPreferenceColumns': readerColumns,
 './ReaderWebtoonSettings': evaluate(model+'ReaderWebtoonSettings.ets',{}),
 '../i18n/AppStrings':{AppStrings:{get:s=>s}},'./ComicModels':{ReadingDirection},
 '../state/ReaderModeState':{...modeState,ReaderModeSnapshot:class{constructor(...a){this.args=a}},ReaderModeStateBridge:{publish:v=>published.push(v),snapshot:columnMode=>({...mod.DEFAULT_READER_PREFERENCES,columnMode})}},
 '../state/AppearanceState':{connectAppearanceState:()=>appearance}
});
const ctx={filesDir:'/owned-memory/preferences'}, store=new mod.ReaderPreferencesStore(ctx), other=new mod.ReaderPreferencesStore(ctx);
(async()=>{
 const native = evaluate(model+'ReaderNativeSuperResolution.ets', {'./ReaderEnhancementRuntime':{}});
 const catalog = evaluate(model+'ReaderSuperResolutionModelRegistry.ets', {
  '../state/ReaderModeState':modeState, './ReaderNativeSuperResolution':native
 }).ReaderSuperResolutionModelRegistry;
 const ids = catalog.all().map(def => def.id);
 const models = modeState.ReaderSuperResolutionModel;
 assert.deepEqual(new Set(ids), new Set(Object.values(models).filter(id => id !== models.NONE)));
 for (const def of catalog.all()) {
  assert.equal(mod.normalizeReaderSuperResolutionModel(def.id), def.id);
  assert.ok(def.title || def.titleStringKey);
 }
 assert.equal(mod.normalizeReaderSuperResolutionModel('unknown-model'), models.NONE);
 const mixed = [models.QUICKSRNET_MEDIUM_2X, models.WAIFU2X_FAST_NOISE2];
 assert.deepEqual(ids.filter(id => mixed.includes(id)), mixed.slice().reverse());
 assert.equal(catalog.preferredInstalled(mixed), models.QUICKSRNET_MEDIUM_2X);
 assert.equal(catalog.preferredInstalled([]), models.NONE);
 assert.equal(catalog.preferredInstalled([], models.WAIFU2X_ART_NOISE0_2X), models.WAIFU2X_ART_NOISE0_2X);
 for (const mode of [null, 'auto_page']) {
  const legacy = await rdb.relationalStore.getRdbStore({ filesDir: '/owned-memory/v6/' + mode }, {});
  await legacy.execute('CREATE TABLE reader_preferences (id INTEGER PRIMARY KEY, page_mode TEXT, reading_direction TEXT, ' +
   'image_fit_mode TEXT, show_page_number INTEGER, page_turn_animation TEXT, theme_mode TEXT)');
  await legacy.execute(readerColumns.CREATE_READER_SHARED_PREFERENCES);
  await legacy.execute('INSERT INTO reader_preferences (id, page_mode, theme_mode) VALUES (1, ?, ?)', [mode, 'dark']);
  const transaction = await legacy.createTransaction();
  await readerColumns.migrateSharedReaderPreferences(transaction);
  await transaction.commit();
  const actual = await legacy.querySql('SELECT page_mode FROM reader_shared_preferences');
  assert.equal(actual.goToNextRow(), mode !== null);
  if (mode !== null) assert.equal(actual.getString(0), 'single_page');
  actual.close();
  const local = await legacy.querySql('SELECT page_mode, theme_mode FROM reader_preferences');
  assert.equal(local.goToNextRow(), true);
  assert.equal(local.getValue(0), mode);
  assert.equal(local.getString(1), 'dark');
  local.close();
 }
 const syncContext={filesDir:'/owned-memory/sync-preferences'};
 const syncStore=new mod.ReaderPreferencesStore(syncContext);
 const missing=await syncStore.captureDeviceSyncPreferences();
 assert.deepEqual(missing.unsetFields,['mode','animation','page-number','image-fit']);
 const syncDb=await database.openUserDataDatabase(syncContext);
 for (const id of ['known','horizontal']) {
  syncDb.executeSync('INSERT INTO reader_source_history (comic_id) VALUES (?)',[id]);
 }
 const page={pageMode:'double_page',readingDirection:ReadingDirection.RIGHT_TO_LEFT};
 const modes={known:page,unknown:page,horizontal:{...page,pageMode:'horizontal_continuous_scroll'}};
 await syncStore.applyDeviceSyncPreferences({...await syncStore.captureLocalSyncPreferences(),books:modes});
 const tableIds=table=>{
  const rows=syncDb.querySqlSync('SELECT comic_id FROM '+table+' ORDER BY rowid');
  const ids=[];
  try {while(rows.goToNextRow())ids.push(rows.getString(0))} finally {rows.close()}
  return ids;
 };
 assert.deepEqual(tableIds('book_reader_modes'),['known']);
 assert.deepEqual(tableIds('book_reader_modes_local'),['unknown','horizontal']);
 assert.deepEqual((await syncStore.captureDeviceSyncPreferences()).unsetFields,missing.unsetFields);
 const legacySyncContext={filesDir:'/owned-memory/legacy-sync-preferences'};
 const syncData=new Map(); data.set(legacySyncContext.filesDir,syncData);
 syncData.set('reader.pageMode','auto_page');
 syncData.set('reader.showPageNumber',false);
 syncData.set('reader.pageTurnAnimation',mod.DEFAULT_READER_PREFERENCES.pageTurnAnimation);
 syncData.set(mod.SERIES_MODE_OVERRIDES_KEY,JSON.stringify({
   book:{pageMode:'auto_page',readingDirection:ReadingDirection.RIGHT_TO_LEFT},
 }));
 const snapshot=await new mod.ReaderPreferencesStore(legacySyncContext).captureDeviceSyncPreferences();
 assert.deepEqual(snapshot.unsetFields,['image-fit']);
 assert.equal(snapshot.showPageNumber,false);
 assert.equal(snapshot.mode.pageMode,'single_page');
 assert.deepEqual(snapshot.books.book,{pageMode:'single_page',readingDirection:ReadingDirection.RIGHT_TO_LEFT});
 // A receipt failure after applying a different remote mode must restore the
 // actual local layout and missing columns, even after reopening the store.
 const legacyOwner=new mod.ReaderPreferencesStore(legacySyncContext);
 const recovery=JSON.parse(JSON.stringify(await legacyOwner.captureLocalSyncPreferences()));
 await legacyOwner.applyDeviceSyncPreferences({...snapshot,mode:{...snapshot.mode,pageMode:'continuous_scroll'},books:{}});
 const recovered=new mod.ReaderPreferencesStore(legacySyncContext);
 await recovered.applyDeviceSyncPreferences(recovery);
 assert.equal((await recovered.load()).pageMode,'auto_page');
 assert.equal((await recovered.loadForComic('book')).pageMode,'auto_page');
 assert.deepEqual(await recovered.captureLocalSyncPreferences(),recovery);
 assert.deepEqual(await recovered.captureDeviceSyncPreferences(),snapshot);

 const horizontalContext={filesDir:'/owned-memory/horizontal-continuous'};
 const horizontalStore=new mod.ReaderPreferencesStore(horizontalContext);
 await horizontalStore.savePageMode('horizontal_continuous_scroll');
 const horizontalBook=await horizontalStore.loadForComic('book');
 await horizontalStore.saveChangesForComic('book',horizontalBook,{
  ...horizontalBook,readingDirection:ReadingDirection.RIGHT_TO_LEFT
 });
 const horizontalWire=await horizontalStore.captureDeviceSyncPreferences();
 assert.equal(horizontalWire.mode.pageMode,'single_page');
 assert.deepEqual(horizontalWire.books.book,{pageMode:'single_page',readingDirection:ReadingDirection.RIGHT_TO_LEFT});
 await horizontalStore.applyDeviceSyncPreferences(horizontalWire);
 assert.equal((await horizontalStore.load()).pageMode,'horizontal_continuous_scroll');
 const reopenedHorizontalBook=await horizontalStore.loadForComic('book');
 assert.equal(reopenedHorizontalBook.pageMode,'horizontal_continuous_scroll');
 assert.equal(reopenedHorizontalBook.readingDirection,ReadingDirection.RIGHT_TO_LEFT);
 const horizontalRdb=await rdb.relationalStore.getRdbStore(horizontalContext,{});
 const portableMode=await horizontalRdb.querySql('SELECT page_mode FROM reader_shared_preferences');
 assert.equal(portableMode.goToNextRow(),true);
 assert.equal(portableMode.getString(0),'single_page');
 portableMode.close();

 let applied=[];ctx.getApplicationContext=()=>({setColorMode:n=>{if(n===0 && ctx.failTheme)throw Error('platform_fail');applied.push(n)}});
 await store.save(mod.DEFAULT_READER_PREFERENCES);assert.deepEqual(applied,[]);
 mod.bindReaderThemeWindow(ctx);await store.load();assert.deepEqual(applied,[-1]);
 await store.saveThemeMode('dark');assert.equal(appearance.colorMode,0);
 await store.saveThemeMode('light');assert.equal(appearance.colorMode,1);
 await store.saveThemeMode('system');assert.equal(appearance.colorMode,-1);assert.deepEqual(applied,[-1,0,1,-1]);
 failCommit();await assert.rejects(()=>store.saveThemeMode('dark'));assert.equal((await store.load()).themeMode,'system');assert.equal(applied.at(-1),-1);
 ctx.failTheme=true;await assert.rejects(()=>store.saveThemeMode('dark'),/platform_fail/);assert.equal((await store.load()).themeMode,'system');ctx.failTheme=false;
 mod.unbindReaderThemeWindow();await store.saveThemeMode('dark');assert.equal(applied.at(-1),-1);mod.bindReaderThemeWindow(ctx);await store.load();assert.equal(applied.at(-1),0);
 await store.save(mod.DEFAULT_READER_PREFERENCES);published.length=0;
 assert.equal((await store.loadForComic('strip', 'webtoon')).pageMode, 'continuous_scroll');
 assert.equal((await store.loadForComic('manga', 'manga')).readingDirection, ReadingDirection.RIGHT_TO_LEFT);
 assert.equal((await store.loadForComic('unknown')).readingDirection, ReadingDirection.LEFT_TO_RIGHT);
 assert.equal((await store.load()).pageMode, 'single_page');
 // An existing v12 database has rows in both tables and no input-size column.
 const oldContext={filesDir:'/owned-memory/v12-sr'};
 const oldStore=new mod.ReaderPreferencesStore(oldContext);
 const full=await oldStore.load();
 await oldStore.save({...full,superResolutionEnabled:true});
 await oldStore.saveChangesForComic('ink',full,{...full,superResolutionMaxHeight:1000});
 const oldDb=await database.openUserDataDatabase(oldContext);
 // v13 introduced the scale column. Later schema upgrades (including v18 in
 // dca6c9bda) must reach the same version as a fresh database, not stop at v13.
 const freshVersion=oldDb.version;
 assert.ok(freshVersion>=13);
 for(const table of ['reader_preferences','book_reader_preferences']) {
  await oldDb.execute('ALTER TABLE '+table+' DROP COLUMN super_resolution_input_percent');
 }
 oldDb.version=12;
 // Reopen via the version check, independently from the already-open connection cache.
 await openDatabaseModule().openUserDataDatabase(oldContext);
 assert.equal(oldDb.version,freshVersion);
 // An absent scale follows Auto. An explicit original-size choice survives a reload.
 const inherited=await oldStore.loadForComic('ink');
 assert.deepEqual([inherited.superResolutionInputPercent,inherited.superResolutionMaxHeight],[-1,1000]);
 await oldStore.saveChangesForComic('ink',inherited,{...inherited,superResolutionInputPercent:80});
 assert.equal((await oldStore.loadForComic('ink')).superResolutionInputPercent,80);
 assert.equal((await oldStore.loadForComic('other')).superResolutionInputPercent,-1);
 const globalScale=await oldStore.load();
 await oldStore.saveChanges(globalScale,{...globalScale,superResolutionInputPercent:100});
 assert.equal((await new mod.ReaderPreferencesStore(oldContext).loadForComic('other')).superResolutionInputPercent,100);
 assert.equal((await oldStore.loadForComic('ink')).superResolutionInputPercent,80);
 const scaled=await oldStore.loadForComic('ink');
 await oldStore.saveChangesForComic('ink',scaled,{...scaled,superResolutionInputPercent:-1});
 assert.equal((await oldStore.loadForComic('ink')).superResolutionInputPercent,-1);
 assert.equal(mod.normalizeReaderSuperResolutionInputPercent(0),-1);
 const legacySeries=mod.normalizeReaderSeriesPreferenceOverrides('{"ink":{"superResolutionMaxHeight":1000}}');
 assert.deepEqual([legacySeries.ink.superResolutionMaxHeight,legacySeries.ink.superResolutionInputPercent],[1000,-1]);
 assert.equal(mod.SERIES_OVERRIDES_KEY,'reader.seriesOverrides.v1');
 const presets=new mod.ReaderPreferencesStore({filesDir:'/owned-memory/named-layouts'});
 const equal=await presets.load();
 const keys=['pageMode','readingDirection','spreadLayoutMode','wideImageMode','imageScaleType','zoomStart',
  'pageGapMode','continuousPageGapMode','webtoonWidth','trimPageMarginsEnabled','cropStrength'];
 const changed={...equal,pageMode:'double_page',readingDirection:ReadingDirection.RIGHT_TO_LEFT,spreadLayoutMode:'split',
  wideImageMode:'split_wide_pages',imageScaleType:5,zoomStart:4,pageGapMode:'wide',continuousPageGapMode:'normal',
  webtoonWidth:70,trimPageMarginsEnabled:true,cropStrength:'strong',autoPageSeconds:12};
 await assert.rejects(presets.createPreset('   ',equal));
 await assert.rejects(presets.createPreset('a'.repeat(33),equal));
 const [first]=await presets.createPreset('  分页  ',{...equal,autoPageSeconds:9});
 assert.equal(first.name,'分页');
 assert.deepEqual(Object.keys(first.layout).sort(),keys.slice().sort());
 const [,second]=await presets.createPreset('双页',changed);
 for (const field of ['pageMode','readingDirection']) {
  const partial=await presets.saveChangesForComic(field,equal,{...equal,[field]:changed[field]});
  await presets.saveChangesForComic(field,partial,{...first.applyTo(partial),autoPageSeconds:8},
   undefined,readerColumns.PRESET_LAYOUT_KEYS);
 }
 await presets.movePreset(second.id,0);
 await presets.renamePreset(first.id,'改名');
 assert.deepEqual((await presets.layoutPresets()).map(x=>[x.sortOrder,x.name]),[[0,'双页'],[1,'改名']]);
 await presets.deletePreset(first.id);
 await presets.save(changed);
 const latest=await presets.load();
 for (const field of ['pageMode','readingDirection']) {
  const pinned=await presets.loadForComic(field);
  for (const key of keys) {
   assert.notEqual(latest[key],equal[key],key);
   assert.equal(pinned[key],equal[key],key);
  }
  assert.equal(pinned.autoPageSeconds,latest.autoPageSeconds);
  await presets.clearSeriesOverride(field);
  assert.equal(await presets.hasBookOverride(field),false);
  const reset=await presets.loadForComic(field);
  for (const key of keys) assert.equal(reset[key],latest[key],key);
 }
 assert.deepEqual([...mod.READER_PAGE_GAP_OPTIONS],['none','compact','normal','wide']);
 assert.deepEqual([...mod.READER_PAGE_GAP_OPTIONS,'unknown'].map(mod.pagedPageGapVp),[0,2,8,18,8]);
 assert.equal(mod.normalizeReaderPageGapMode('unknown'),'normal');
 const paged=await store.loadForComic('paged');
 await store.saveChangesForComic('paged',paged,{...paged,pageGapMode:'none'});
 assert.equal((await new mod.ReaderPreferencesStore(ctx).loadForComic('paged')).pageGapMode,'none');
 const webtoonDefault=await store.load();
 assert.equal(webtoonDefault.continuousPageGapMode,'none');
 assert.equal(mod.normalizeReaderContinuousPageGapMode('unknown'),'none');
 assert.deepEqual(['none','compact','normal','wide'].map(mod.continuousPageGapVp),[0,4,10,18]);
 assert.equal(webtoonDefault.webtoonWidth,100);
 assert.equal(webtoonDefault.webtoonTurnDistance,75);
 const webtoonStrip=await store.loadForComic('strip');
 await store.saveChangesForComic('strip',webtoonStrip,{
  ...webtoonStrip,webtoonWidth:60,imageScaleType:4
 });
 await other.saveChanges(webtoonDefault,{...webtoonDefault,webtoonTurnDistance:85,zoomStart:3,imageScaleType:6});
 const savedStrip=await new mod.ReaderPreferencesStore(ctx).loadForComic('strip');
 assert.deepEqual([savedStrip.webtoonWidth,savedStrip.webtoonTurnDistance],[60,85]);
 assert.deepEqual([savedStrip.imageScaleType,savedStrip.zoomStart],[4,3]);
 assert.equal((await store.loadForComic('other-strip')).imageScaleType,6);
 assert.equal((await store.loadForComic('other-strip')).webtoonWidth,100);
 await other.saveContinuousPageGapMode('wide');
 const inheritedStrip=await store.loadForComic('strip');
 assert.equal(inheritedStrip.continuousPageGapMode,'wide');
 await store.saveChangesForComic('strip',inheritedStrip,{...inheritedStrip,continuousPageGapMode:'none'});
 await other.saveChanges(webtoonDefault,{...webtoonDefault,continuousPageGapMode:'normal'});
 assert.equal((await new mod.ReaderPreferencesStore(ctx).loadForComic('strip')).continuousPageGapMode,'none');
 assert.equal((await store.loadForComic('other-strip')).continuousPageGapMode,'normal');
 await store.clearSeriesOverride('strip');
 assert.equal((await store.loadForComic('strip')).continuousPageGapMode,'normal');
 assert.equal((await store.loadForComic('strip')).imageScaleType,6);
 assert.equal((await store.loadForComic('strip')).webtoonWidth,100);
 await store.save(mod.DEFAULT_READER_PREFERENCES);
 const displayBase=await store.load();
 const gray={...displayBase,displaySettings:{...displayBase.displaySettings,grayscale:true}};
 const tint={...displayBase,displaySettings:{...displayBase.displaySettings,filterEnabled:true,red:160,alpha:64}};
 await Promise.all([store.saveChanges(displayBase,gray),other.saveChanges(displayBase,tint)]);
 let visual=await new mod.ReaderPreferencesStore(ctx).load();
 assert.equal(visual.displaySettings.grayscale,true);assert.equal(visual.displaySettings.red,160);
 assert.equal(visual.displaySettings.alpha,64);assert.equal(visual.displaySettings.filterEnabled,true);
 failCommit();await assert.rejects(()=>store.saveChanges(visual,{...visual,displaySettings:{...visual.displaySettings,inverted:true}}));
 assert.equal((await store.load()).displaySettings.inverted,false);
 await store.save(mod.DEFAULT_READER_PREFERENCES);

 await store.savePreloadWifiOnly(true);
 assert.equal((await new mod.ReaderPreferencesStore(ctx).load()).preloadWifiOnly,true);
 assert.equal((await store.load()).imageLongPressMenuEnabled,true);
 await other.saveImageLongPressMenuEnabled(false);
 const holdInherited=await store.loadForComic('hold-book');
 assert.equal(holdInherited.imageLongPressMenuEnabled,false);
 await store.saveChangesForComic('hold-book',holdInherited,{...holdInherited,imageLongPressMenuEnabled:true});
 assert.equal((await other.loadForComic('hold-book')).imageLongPressMenuEnabled,true);
 assert.equal((await store.loadForComic('other-book')).imageLongPressMenuEnabled,false);
 await store.clearSeriesOverride('hold-book');
 assert.equal((await other.loadForComic('hold-book')).imageLongPressMenuEnabled,false);
 failCommit();await assert.rejects(()=>store.saveImageLongPressMenuEnabled(true),/fixture_database_commit_failed/);
 assert.equal((await other.load()).imageLongPressMenuEnabled,false);
 await store.saveImageLongPressMenuEnabled(true);
 await Promise.all([store.saveDoubleTapZoomEnabled(false),other.saveDoubleTapIntervalMs(200)]);
 const tapPrefs=await new mod.ReaderPreferencesStore(ctx).load();
 assert.equal(tapPrefs.doubleTapZoomEnabled,false);assert.equal(tapPrefs.doubleTapIntervalMs,200);
 assert.equal((await store.loadForComic('tap-book')).doubleTapIntervalMs,200);
 failCommit();await assert.rejects(()=>store.saveDoubleTapZoomEnabled(true),/fixture_database_commit_failed/);
 assert.equal((await store.load()).doubleTapZoomEnabled,false);
 await Promise.all([store.savePreloadPages(5),other.saveAutoPageSeconds(9)]);
 const both=await store.load();const preserved=both.preloadPages===5 && both.autoPageSeconds===9;
 console.log(JSON.stringify({crossInstanceFieldsPreserved:preserved,preloadPages:both.preloadPages,autoPageSeconds:both.autoPageSeconds}));
 assert.ok(preserved,'different setting writes must both survive');
 const before=await store.load();const one={...before,showPageNumber:false};const two={...before,preloadPages:3};
 await Promise.all([store.saveChanges(before,one),other.saveChanges(before,two)]);
 const merged=await store.load();assert.equal(merged.showPageNumber,false);assert.equal(merged.preloadPages,3);
 // Adopted crop strength uses the same serialized delta owner, not a shadow preference store.
 const cropBefore=await store.load();
 await Promise.all([
  store.saveChanges(cropBefore,{...cropBefore,trimPageMarginsEnabled:true,cropStrength:'strong'}),
  other.saveChanges(cropBefore,{...cropBefore,autoPageSeconds:8})
 ]);
 const cropped=await store.load();assert.equal(cropped.trimPageMarginsEnabled,true);assert.equal(cropped.cropStrength,'strong');assert.equal(cropped.autoPageSeconds,8);
 assert.equal((await store.loadForComic('crop-book')).cropStrength,'strong');
 const baseline=await store.load();
 await Promise.all([
  store.saveChangesForComic('A',baseline,{...baseline,pageMode:'double_page',readingDirection:ReadingDirection.RIGHT_TO_LEFT,columnMode:'even_left'}),
  other.saveChangesForComic('B',baseline,{...baseline,pageMode:'vertical_page',autoPageSeconds:11})
 ]);
 const a=await store.loadForComic('A'), b=await other.loadForComic('B'), global=await store.load();
 assert.equal(a.pageMode,'double_page');assert.equal(a.readingDirection,ReadingDirection.RIGHT_TO_LEFT);
 assert.equal(b.pageMode,'vertical_page');assert.equal(global.pageMode,baseline.pageMode);assert.equal(global.columnMode,baseline.columnMode);assert.equal(global.autoPageSeconds,baseline.autoPageSeconds);assert.equal(b.autoPageSeconds,11);
 // A book edit preserves the global value and any other book's override.
 await store.saveChangesForComic('A',a,{...a,keepScreenAwake:false});
 assert.equal((await store.load()).autoPageSeconds,baseline.autoPageSeconds);assert.equal((await store.loadForComic('B')).pageMode,'vertical_page');
 await store.clearSeriesOverride('A');assert.equal((await store.loadForComic('A')).pageMode,baseline.pageMode);assert.equal((await store.loadForComic('B')).pageMode,'vertical_page');
 const pending=store.savePreloadPages(4);assert.throws(()=>activity.beginRestore(),/backup_restore_busy/);await pending;
 published.length=0;failCommit();await assert.rejects(()=>other.savePreloadPages(2),/fixture_database_commit_failed/);assert.equal(published.length,0,'failed commit must not publish committed runtime state');
 await store.savePreloadPages(5);assert.equal((await store.load()).preloadPages,5,'rejected operation must not poison owner');
 activity.beginRestore();await assert.rejects(()=>store.savePreloadPages(1),/backup_restore_busy/);await store.saveForBackupRestore(baseline);activity.finishRestore();
 assert.equal((await store.load()).preloadPages,baseline.preloadPages);
 // Old persisted backend choices and backups must open with the remaining shared reader.
 const oldBackendContext={filesDir:'/owned-memory/old-backend'};
 const cacheForMigration=new Map(); data.set(oldBackendContext.filesDir,cacheForMigration);
 cacheForMigration.set('reader.readerImplementation','legacy');
 assert.equal((await new mod.ReaderPreferencesStore(oldBackendContext).load()).readerImplementation,'shared');
 activity.beginRestore();
 await store.saveForBackupRestore({...baseline,readerImplementation:'legacy'});
 activity.finishRestore();
 assert.equal((await store.load()).readerImplementation,'shared');
 // A rejected per-book edit must not enter the Preferences cache or a later unrelated save.
 await store.save(mod.DEFAULT_READER_PREFERENCES);
 const seed=await store.loadForComic('book-B');
 await store.saveChangesForComic('book-B',seed,{...seed,pageMode:'vertical_page'});
 const readRows=()=>rdb.readReaderPreferences(ctx.filesDir);
 const beforeBookEdit=readRows();
 const aBefore=await store.loadForComic('book-A');
 failCommit();published.length=0;
 await assert.rejects(()=>store.saveChangesForComic('book-A',aBefore,{...aBefore,pageMode:'double_page'}),/fixture_database_commit_failed/);
 assert.deepEqual(readRows(),beforeBookEdit,'failed book commit must restore all persisted values');
 assert.equal(published.length,0,'failed book commit must not publish new reader mode');
 await other.savePreloadPages(4);
 assert.deepEqual(readRows().filter(row=>row.domain.includes('seriesModeOverrides')), beforeBookEdit.filter(row=>row.domain.includes('seriesModeOverrides')),'unrelated commit must not resurrect failed book override');
 assert.equal((await store.loadForComic('book-A')).pageMode,aBefore.pageMode);
 assert.equal((await store.loadForComic('book-B')).pageMode,'vertical_page');
 const completedTransactions=rdb.commits;
 await store.saveChangesForComic('book-A',aBefore,{...aBefore,pageMode:'double_page'});
 assert.equal(rdb.commits-completedTransactions,1,'layout projection and inheritance must commit in one transaction');
 const beforeReset=readRows();failCommit();
 await assert.rejects(()=>store.clearSeriesOverride('book-A'),/fixture_database_commit_failed/);
 assert.deepEqual(readRows(),beforeReset,'failed reset must restore original per-book payload');
 await other.saveAutoPageSeconds(7);
 assert.equal((await store.loadForComic('book-A')).pageMode,'double_page','unrelated save must not commit a failed reset');
 assert.equal((await store.loadForComic('book-B')).pageMode,'vertical_page');
 await store.clearSeriesOverride('book-A');
 assert.equal((await store.loadForComic('book-A')).pageMode,(await store.load()).pageMode);
 assert.equal((await store.loadForComic('book-B')).pageMode,'vertical_page');

 // Explicit commands reconcile legacy WEBTOON, while merely reopening does not migrate records.
 const modeBase={...await store.load(),pageMode:'single_page',readingDirection:ReadingDirection.RIGHT_TO_LEFT};
 await store.save(modeBase);
 await store.savePageMode('continuous_scroll');
 assert.equal((await store.load()).readingDirection,ReadingDirection.RIGHT_TO_LEFT,'vertical mode retains dormant RTL');
 await store.savePageMode('double_page');
 assert.equal((await store.load()).readingDirection,ReadingDirection.RIGHT_TO_LEFT);
 await store.saveReadingDirection(ReadingDirection.WEBTOON);
 assert.equal((await store.load()).pageMode,'continuous_scroll');
 await store.savePageMode('single_page');
 assert.equal((await store.load()).readingDirection,ReadingDirection.LEFT_TO_RIGHT,'explicit non-continuous command clears legacy WEBTOON');
 const globalChoice=await store.load();
 await store.saveChangesForComic('mode-reopen',globalChoice,{...globalChoice,pageMode:'continuous_scroll',readingDirection:ReadingDirection.RIGHT_TO_LEFT});
 const reopened=new mod.ReaderPreferencesStore(ctx);
 assert.equal((await reopened.loadForComic('mode-reopen')).pageMode,'continuous_scroll');
 assert.equal((await reopened.loadForComic('mode-reopen')).readingDirection,ReadingDirection.RIGHT_TO_LEFT);
 await reopened.clearSeriesOverride('mode-reopen');
 assert.equal((await reopened.loadForComic('mode-reopen')).pageMode,globalChoice.pageMode);
 assert.equal((await reopened.loadForComic('mode-reopen')).readingDirection,globalChoice.readingDirection);
 await reopened.save({...globalChoice,pageMode:'single_page',readingDirection:ReadingDirection.WEBTOON});
 const unchanged=readRows();
 const legacyReopened=new mod.ReaderPreferencesStore(ctx);
 assert.equal((await legacyReopened.load()).readingDirection,ReadingDirection.WEBTOON);
 assert.deepEqual(readRows(),unchanged,'loading does not migrate persistent mode records');
 let globalBanner = await store.load(); globalBanner.bannerFilter='auto'; await store.saveChanges(await store.load(),globalBanner);
 let bookA=await store.loadForComic('banner-a');assert.equal(bookA.bannerFilter,'auto');assert.equal(bookA.bannerFilterOverride,'global');
 await store.saveChangesForComic('banner-a',bookA,{...bookA,bannerFilterOverride:'off'});
 assert.equal((await other.loadForComic('banner-a')).bannerFilterOverride,'off');
 assert.equal((await other.loadForComic('banner-b')).bannerFilterOverride,'global');
 assert.equal((await other.load()).bannerFilter,'auto');
 bookA=await store.loadForComic('banner-a'); failCommit();
 await assert.rejects(store.saveChangesForComic('banner-a',bookA,{...bookA,bannerFilterOverride:'source'}));
 assert.equal((await store.loadForComic('banner-a')).bannerFilterOverride,'off');
 await store.copyBannerOverride('banner-a','banner-copy',false);
 assert.equal((await store.loadForComic('banner-copy')).bannerFilterOverride,'off');
 await store.saveChangesForComic('banner-a',bookA,{...bookA,bannerFilterOverride:'global'});
 assert.equal((await store.loadForComic('banner-a')).bannerFilterOverride,'global');
 await store.copyBannerOverride('banner-copy','',true);assert.equal((await store.loadForComic('banner-copy')).bannerFilterOverride,'global');
 // An explicit setting affects only this book. Untouched settings, including the
 // other fields in the same filter or layout, continue to inherit later changes.
 const localBook = await store.loadForComic('sparse');
 await store.saveChangesForComic('sparse',localBook,{...localBook,pageMode:'double_page',
  superResolutionEnabled:true,superResolutionModel:'system',
  displaySettings:{...localBook.displaySettings,red:91},bannerFilterOverride:'off'});
 const oldGlobal = await store.load();
 await other.saveChanges(oldGlobal,{...oldGlobal,readingDirection:ReadingDirection.RIGHT_TO_LEFT,
  displaySettings:{...oldGlobal.displaySettings,red:21,blue:62}});
 const sparse = await other.loadForComic('sparse');
 const untouched = await other.loadForComic('untouched');
 assert.equal(sparse.pageMode,'double_page');
 assert.equal(sparse.readingDirection,ReadingDirection.RIGHT_TO_LEFT);
 assert.equal(sparse.superResolutionEnabled,true);
 assert.equal(sparse.displaySettings.red,91);
 assert.equal(sparse.displaySettings.blue,62);
 assert.equal(sparse.bannerFilterOverride,'off');
 assert.equal(untouched.superResolutionEnabled,oldGlobal.superResolutionEnabled);
 assert.equal(untouched.displaySettings.red,21);
 const favorite = 'reader_screen_orientation_title';
 assert.deepEqual(await store.toggleFavoriteSetting(favorite),[favorite]);
 assert.deepEqual(await other.favoriteSettingKeys(),[favorite]);
 failCommit();
 await assert.rejects(store.clearSeriesOverride('sparse'),/fixture_database_commit_failed/);
 assert.equal((await store.loadForComic('sparse')).displaySettings.red,91);
 assert.equal((await store.loadForComic('sparse')).bannerFilterOverride,'off');
 await store.clearSeriesOverride('sparse');
 assert.deepEqual(await store.loadForComic('sparse'),untouched);
 assert.equal(await store.hasBookOverride('sparse'),false);
 assert.deepEqual(await other.favoriteSettingKeys(),[favorite],'book reset preserves favorite shortcuts');
 assert.deepEqual(await other.toggleFavoriteSetting(favorite),[]);
 assert.equal(await store.hasBookOverride('B'),true);
 // Approved switch migration reads old global/book values without changing off.
 const legacyBannerContext={filesDir:'/owned-memory/legacy-banner'};
 const oldDisk=new Map(); data.set(legacyBannerContext.filesDir,oldDisk); oldDisk.set('reader.bannerFilter','source');
 oldDisk.set('reader.bannerFilterOverrides.v1',JSON.stringify({'old-source':'source','old-auto':'auto','old-off':'off'}));
 const migrated=new mod.ReaderPreferencesStore(legacyBannerContext);
 assert.equal((await migrated.load()).bannerFilter,'auto');
 assert.equal((await migrated.loadForComic('old-source')).bannerFilterOverride,'auto');
 assert.equal((await migrated.loadForComic('old-auto')).bannerFilterOverride,'auto');
 assert.equal((await migrated.loadForComic('old-off')).bannerFilterOverride,'off');
 const globalBefore=await migrated.load();await migrated.saveChanges(globalBefore,{...globalBefore,bannerFilter:'off'});
 assert.equal((await migrated.loadForComic('inherited')).bannerFilterOverride,'global');
 assert.equal((await migrated.loadForComic('inherited')).bannerFilter,'off');
 assert.equal((await migrated.loadForComic('old-source')).bannerFilterOverride,'auto','book-on override survives global-off');
 console.log('PASS: banner global inheritance, book isolation, failed write rollback, migration copy and removal');
 console.log('PASS: mode commands, dormant RTL, legacy WEBTOON, global restore and fresh store reopen');
 console.log('PASS: one book commit, rejected override/reset transaction rollback, later unrelated commits and other-book isolation');
 console.log('PASS: legacy backend preference and backup migrate to shared reader');
 console.log('PASS: common mutation owner, field deltas, two book overrides, reset, restore admission, commit publication and rejection recovery');
})().finally(()=>rdb.close()).catch(e=>{console.error(e);process.exitCode=1});
