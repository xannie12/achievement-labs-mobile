package org.achievementlabs.mobile;
import android.app.*;import android.os.*;import android.content.*;import org.json.*;
import java.util.*;import java.util.concurrent.*;import java.io.*;import java.time.*;import java.lang.ref.WeakReference;
final class SessionEngine extends ContextWrapper {
 final Handler main=new Handler(Looper.getMainLooper());volatile WeakReference<MainActivity> screen=new WeakReference<>(null);
 Vault vault;Catalogue catalogue;Stats stats;JSONObject disk=new JSONObject(),account,prefs=new JSONObject(),pending;JSONObject savedQueues=new JSONObject();JSONArray previousQueue=new JSONArray();JSONArray games=new JSONArray(),queue=new JSONArray();
 final Map<String,JSONObject> foundTitles=new LinkedHashMap<>();
 final ExecutorService work=Executors.newSingleThreadExecutor(),sessions=Executors.newFixedThreadPool(2);
 volatile boolean foreground,backgroundReady,queueRunning,spoofRunning,preview;volatile long nextAt,spoofStarted,queueStarted;
 volatile String nextQueueName="",nextQueueGame="";
 volatile String eventTokenProbeStatus="";volatile String playtimeDiagnostics="";volatile String titleUnlockDiagnostics="";volatile String statsDiagnostics="";volatile boolean freshSignInPending;
 volatile String spoofTitle="",spoofStatus="Not spoofing",notice="Ready";Future<?> queueJob,spoofJob;String previewPage="home";
 final Object stateLock=new Object();final Core.SessionGate queueGate=new Core.SessionGate(),spoofGate=new Core.SessionGate();
 SessionEngine(Context context,boolean previewMode,String startPage){super(context.getApplicationContext());
try{preview=BuildConfig.DEBUG&&previewMode;previewPage=startPage;vault=new Vault(this);catalogue=new Catalogue(this);stats=new Stats(this);if(preview)fixture();else{disk=vault.read();account=disk.optJSONObject("account");PresenceState.clear(account);prefs=disk.optJSONObject("prefs");if(prefs==null)prefs=new JSONObject();catalogue.synced=disk.optJSONObject("synced");if(catalogue.synced==null)catalogue.synced=new JSONObject();loadAccountCache();}}catch(Exception e){account=null;notice="Protected storage or catalogue could not be read. Existing files were retained.";}
 }
 void maintain(){if(preview||!foreground||queueRunning||spoofRunning)return;try{long now=System.currentTimeMillis();maybeMintEventToken(false);if(account!=null&&prefs.optBoolean("autoRefresh",true)&&now-prefs.optLong("lastLibrary")>60000){refresh();prefs.put("lastLibrary",now);save();}if((catalogue.empty()&&now-prefs.optLong("lastEvents")>60000)||(prefs.optBoolean("autoEvents",true)&&now-prefs.optLong("lastEvents")>3600000)){handle("events",new JSONObject());prefs.put("lastEvents",now);save();}}catch(Exception e){notice=safe(e);}try{emit("external",publicState(true),null);}catch(Exception ignored){}}
 void maybeMintEventToken(boolean force)throws Exception{synchronized(stateLock){
  if(preview||!foreground)return;
  if(account==null){if(force)throw new MobileEventTokens.Failure("Sign in with Microsoft on this device first.");return;}
  if(!MobileEventTokens.eligible(account)){if(force)throw new MobileEventTokens.Failure("Sign in again with Microsoft on this device to request an event token.");return;}
  if(!force&&(!MobileEventTokens.needsRefresh(account)||System.currentTimeMillis()-prefs.optLong("lastEventTokenAttempt")<600000))return;
  String owner=account.getString("xuid");JSONObject before=new JSONObject(account.toString());prefs.put("lastEventTokenAttempt",System.currentTimeMillis());save();
  try{JSONObject next=MobileEventTokens.acquire(before,refresh->{if(account==null||!owner.equals(account.optString("xuid")))throw new Exception("Account changed.");account.put("refreshToken",refresh);save();},MobileEventTokens.LIVE);
   if(account==null||!owner.equals(account.optString("xuid")))throw new Exception("Account changed.");JSONObject retained=new JSONObject(account.toString());account=next;try{save();}catch(Exception failed){account=retained;throw failed;}eventTokenProbeStatus="Xbox issued a matching event token; saved securely. No achievement events were sent.";
  }catch(MobileEventTokens.Failure failed){eventTokenProbeStatus=failed.getMessage();if(force)throw failed;}
 }}
 void fixture()throws Exception{if(!Net.nextPage(new JSONObject().put("continuationToken",JSONObject.NULL)).isEmpty())throw new Exception("Null page regression on Android.");account=new JSONObject().put("xuid","0").put("gamertag","Preview profile").put("gamerscore","12,345").put("authorization","synthetic-offline").put("eventToken","");games=new JSONArray().put(new JSONObject().put("titleId","7").put("name","Example completed game").put("devices",new JSONArray().put("XboxOne")).put("achievement",new JSONObject().put("currentAchievements",50).put("totalAchievements",50)).put("mythic",true)).put(new JSONObject().put("titleId","8").put("name","Another example game").put("devices",new JSONArray().put("PC").put("XboxOne")).put("minutesPlayed",750).put("achievement",new JSONObject().put("currentAchievements",24).put("totalAchievements",80).put("currentGamerscore",420).put("totalGamerscore",1000)));if(previewPage.equals("queue")||previewPage.equals("spoof")||previewPage.equals("session-settings")){prefs.put("backgroundTitle","8");queue=new JSONArray().put(new JSONObject().put("game",games.getJSONObject(1)).put("achievementId","1").put("name","First steps").put("description","Complete the first mission.").put("delay",120).put("status","Waiting"));}} // Debug-only fixture exercises real Android service/lifecycle code without network or credentials.
 void previewBackground()throws Exception{
  if(!BuildConfig.DEBUG||!preview||queueGate.busy())return;
  SessionService.ensure(this);long generation=queueGate.start();queueRunning=true;
  queueJob=sessions.submit(()->{if(!queueGate.begin(generation))return;int ticks=0;try{while(queueGate.running(generation)&&sessionAllowed()){
   try(FileOutputStream out=openFileOutput("preview-background.json",MODE_PRIVATE)){out.write(Core.utf(new JSONObject().put("ticks",++ticks).put("foreground",foreground).put("active",backgroundReady).toString()));}
   Thread.sleep(1000);
  }}catch(Exception ignored){}finally{queueRunning=false;queueGate.finish(generation);push();}});
 }
 void loadAccountCache()throws Exception{String id=account==null?"":account.optString("xuid");JSONObject queues=disk.optJSONObject("queues"),libraries=disk.optJSONObject("libraries");queue=queues==null||queues.optJSONArray(id)==null?new JSONArray():queues.getJSONArray(id);JSONObject librariesByAccount=disk.optJSONObject("gameQueues");savedQueues=librariesByAccount==null||librariesByAccount.optJSONObject(id)==null?new JSONObject():librariesByAccount.getJSONObject(id);previousQueue=QueueLibrary.copy(queue);QueueLibrary.capture(savedQueues,new JSONArray(),queue);games=libraries==null||libraries.optJSONArray(id)==null?new JSONArray():libraries.getJSONArray(id);for(int i=0;i<queue.length();i++){JSONObject q=queue.getJSONObject(i);if(q.optString("status").equals("Submitting"))q.put("status","Unconfirmed — interrupted; check Xbox progress");}}
 void save()throws Exception{if(preview)return;synchronized(stateLock){EventTokenLifetime.sanitize(account);PresenceState.clear(account);if(account==null)disk.remove("account");else{disk.put("account",account);JSONObject qs=disk.optJSONObject("queues"),ls=disk.optJSONObject("libraries");if(qs==null)qs=new JSONObject();if(ls==null)ls=new JSONObject();qs.put(account.getString("xuid"),queue);ls.put(account.getString("xuid"),games);QueueLibrary.capture(savedQueues,previousQueue,queue);JSONObject books=disk.optJSONObject("gameQueues");if(books==null)books=new JSONObject();books.put(account.getString("xuid"),savedQueues);disk.put("gameQueues",books);previousQueue=QueueLibrary.copy(queue);disk.put("queues",qs).put("libraries",ls);}disk.put("prefs",prefs).put("synced",catalogue.synced);vault.save(disk);}}
 JSONObject auth()throws Exception{synchronized(stateLock){if(account==null)throw new Exception("Sign in first.");if(preview)throw new Exception("Offline preview cannot contact Xbox.");String expiry=account.optString("authorizationExpiresAt");boolean expired=false;try{expired=!expiry.isEmpty()&&Instant.parse(expiry).isBefore(Instant.now().plusSeconds(300));}catch(Exception ignored){}if(expired&&!account.optString("refreshToken").isEmpty()){JSONObject before=new JSONObject(account.toString());JSONObject renewed;try{renewed=OAuth.renew(before,refresh->{account.put("refreshToken",refresh);save();});}catch(Exception renewFailed){freshSignInPending=true;throw new Exception("Microsoft sign-in expired. Sign in fresh from Settings, Account.");}account=renewed;freshSignInPending=false;save();}return new JSONObject(account.toString());}}
 JSONObject publicState(boolean full)throws Exception{synchronized(stateLock){JSONObject j=new JSONObject().put("customBackgroundVersion",new File(getFilesDir(),"custom-background.jpg").lastModified()).put("version",BuildConfig.VERSION_NAME+" ("+BuildConfig.VERSION_CODE+")").put("notice",notice).put("eventTokenProbeStatus",eventTokenProbeStatus).put("queue",queue).put("savedQueues",QueueLibrary.summaries(savedQueues)).put("queueRunning",queueRunning).put("queueFinishing",queueGate.finishing()).put("nextAt",nextAt).put("queueStarted",queueStarted).put("nextQueueName",nextQueueName).put("nextQueueGame",nextQueueGame).put("spoofRunning",spoofRunning).put("spoofTitle",spoofTitle).put("spoofStarted",spoofStarted).put("spoofStatus",spoofStatus).put("prefs",prefs).put("preview",preview).put("freshSignInPending",freshSignInPending).put("catalogRevision",catalogue.revision).put("catalogReady",catalogue.ready()).put("underConstructionTitles",catalogue.underConstructionTitles()).put("startPage",preview?previewPage:prefs.optString("launchPage","home"));if(full){j.put("games",games);if(account!=null){JSONObject p=new JSONObject();for(String k:new String[]{"xuid","gamertag","gamerscore","gamerpic","loginProfile"})p.put(k,account.optString(k));p.put("hasEventToken",!account.optString("eventToken").isEmpty()).put("eventTokenExpiresAt",EventTokenLifetime.expiry(account));j.put("account",p);}else j.put("account",JSONObject.NULL);}if(pending!=null)j.put("pending",new JSONObject().put("gamertag",pending.optString("gamertag")).put("eventOnly",pending.optBoolean("eventOnly")).put("signInOnly",pending.optBoolean("signInOnly")).put("sameAccount",account!=null&&account.optString("xuid").equals(pending.optString("xuid"))).put("hasEventToken",!pending.optString("eventToken").isEmpty()));return j;}}
 String safe(Exception e){String s=e.getMessage();if(s==null)return "Operation failed.";if(s.contains("XBL3.0")||s.contains("eyJ"))return "Authorization data was not accepted.";return s.substring(0,Math.min(240,s.length()));}
 void emit(String id,Object result,String error){main.post(()->{MainActivity ui=screen.get();if(ui!=null)ui.emit(id,result,error);});}
 void push(){SessionService.refresh(this);SessionWidget.refresh(this);if(!foreground)return;try{JSONObject state=publicState(false);main.post(()->{MainActivity ui=screen.get();if(ui!=null)ui.runtime(state);});}catch(Exception ignored){}}
 void replaceAccount(JSONObject next)throws Exception{if(queueGate.busy()||spoofGate.busy())throw new Exception("Pause sessions before changing accounts.");save();account=next;eventTokenProbeStatus="";prefs.remove("lastEventTokenAttempt");loadAccountCache();save();}
 void refresh()throws Exception{JSONObject a=auth(),profile=Net.connect(a.getString("authorization"));for(String k:new String[]{"gamertag","gamerpic","gamerscore"})a.put(k,profile.optString(k));JSONArray loaded=Net.games(a);JSONArray totals=new JSONObject(catalogue.asset("achievement-totals.json")).getJSONArray("entries");JSONObject completed=disk.optJSONObject("completion");JSONObject own=completed==null?null:completed.optJSONObject(a.getString("xuid"));for(int i=0;i<loaded.length();i++){JSONObject game=loaded.getJSONObject(i);JSONObject achievement=game.optJSONObject("achievement");if(achievement==null){achievement=new JSONObject();game.put("achievement",achievement);}String id=game.getString("titleId");for(int x=0;x<totals.length();x++){JSONObject t=totals.getJSONObject(x);if(t.getString("titleId").equals(id)&&catalogue.matches(game,t)&&achievement.optInt("totalAchievements",0)<=0)achievement.put("totalAchievements",t.getInt("total"));}if(own!=null&&own.optJSONObject(id)!=null){JSONObject c=own.getJSONObject(id);game.put("mythic",c.optBoolean("mythic"));if(achievement.optInt("totalAchievements",0)<=0)achievement.put("totalAchievements",c.optInt("total"));if(c.optInt("count",0)>achievement.optInt("currentAchievements",0))achievement.put("currentAchievements",c.optInt("count"));}}if(own!=null){java.util.Set<String> present=new java.util.HashSet<>();for(int i=0;i<loaded.length();i++)present.add(loaded.getJSONObject(i).getString("titleId"));
  for(java.util.Iterator<String> it=own.keys();it.hasNext();){String id=it.next();JSONObject stub=own.getJSONObject(id).optJSONObject("appAdded");if(stub!=null&&!present.contains(id))loaded.put(new JSONObject(stub.toString()));}}
 synchronized(stateLock){if(account==null||!account.getString("xuid").equals(a.getString("xuid")))throw new Exception("Account changed during refresh.");for(String field:new String[]{"gamertag","gamerpic","gamerscore"})account.put(field,profile.optString(field));games=loaded;save();}notice="Library refreshed: "+games.length()+" games.";}
 JSONObject lookup(String id)throws Exception{
  JSONObject candidate=TitleSearch.direct(id);if(candidate==null)throw new Exception("Enter a numeric Xbox Title ID.");id=candidate.getString("titleId");
  for(int i=0;i<games.length();i++)if(games.getJSONObject(i).getString("titleId").equals(id))return games.getJSONObject(i);
  JSONObject accountCopy=auth(),found=foundTitles.get(id);if(found!=null)candidate=found;
  try{JSONObject resolved=Net.game(accountCopy,id);if(candidate.optJSONArray("devices")!=null&&candidate.getJSONArray("devices").toString().contains("Xbox360"))resolved.put("devices",candidate.getJSONArray("devices"));return resolved;}
  catch(Net.HttpFailure e){if(e.status==401)throw e;return new JSONObject(candidate.toString());}
  catch(org.json.JSONException e){return new JSONObject(candidate.toString());}
 }
 boolean legacy(JSONObject g){String d=g.optJSONArray("devices")==null?"":g.optJSONArray("devices").toString();return d.contains("Xbox360")||d.contains("GFWL");}
 boolean unlocked(JSONObject row){return "achieved".equalsIgnoreCase(row.optString("progressState"))||row.optBoolean("unlocked");}
 JSONArray rows(JSONObject g,String target)throws Exception{JSONArray rows=Net.achievements(auth(),g,target);boolean event=false;for(int i=0;i<rows.length();i++){JSONObject p=rows.getJSONObject(i).optJSONObject("progression");JSONArray req=p==null?null:p.optJSONArray("requirements");if(Core.eventRequirements(req))event=true;}String titleReason=event&&!legacy(g)?catalogue.unavailable(g.getString("titleId")):"";
  for(int i=0;i<rows.length();i++){JSONObject row=rows.getJSONObject(i);row.put("eventBased",event).put("pack",catalogue.pack(g,row));String reason=legacy(g)?"Xbox 360 / GFWL is read-only on mobile.":event&&!catalogue.mapped(g.getString("titleId"),row.getString("id"))?(titleReason.isEmpty()?"No mapped event data for this achievement.":titleReason):event&&(account==null||account.optString("eventToken").isEmpty())?"Import an event token first.":"";if(!event&&!legacy(g)){try{UUID.fromString(row.optString("serviceConfigId"));}catch(Exception e){reason="Missing service configuration.";}}row.put("unavailable",reason).put("isUnlocked",unlocked(row));}return rows;}
 void completion(JSONObject game,JSONArray rows)throws Exception{if(rows.length()==0)return;int count=0;for(int i=0;i<rows.length();i++)if(unlocked(rows.getJSONObject(i)))count++;String title=game.getString("titleId");boolean mythic=count==rows.length();for(int i=0;i<catalogue.packs.length();i++){JSONObject def=catalogue.packs.getJSONObject(i);if(!def.getString("titleId").equals(title)||!catalogue.matches(game,def))continue;JSONArray packs=def.getJSONArray("packs");for(int x=0;x<packs.length();x++){JSONObject pack=packs.getJSONObject(x);if(!pack.optString("kind").equals("base"))continue;JSONArray wanted=pack.getJSONArray("achievements");boolean all=wanted.length()>0;for(int w=0;w<wanted.length();w++){JSONObject need=wanted.getJSONObject(w);boolean found=false;for(int z=0;z<rows.length();z++){JSONObject row=rows.getJSONObject(z);if(row.optString("id").equals(need.getString("id"))&&row.optString("name").equalsIgnoreCase(need.getString("name"))&&unlocked(row))found=true;}all&=found;}mythic|=all;}}
  JSONObject all=disk.optJSONObject("completion");if(all==null)all=new JSONObject();String xuid=account.getString("xuid");JSONObject own=all.optJSONObject(xuid);if(own==null)own=new JSONObject();JSONObject entry=new JSONObject().put("mythic",mythic).put("total",rows.length()).put("count",count);
  boolean inLibrary=false;for(int i=0;i<games.length();i++)if(games.getJSONObject(i).getString("titleId").equals(title))inLibrary=true;
  if(!inLibrary&&count>0)entry.put("appAdded",new JSONObject().put("titleId",title).put("name",game.optString("name")).put("devices",game.optJSONArray("devices")==null?new JSONArray():game.optJSONArray("devices")).put("displayImage",game.optString("displayImage")).put("achievement",new JSONObject().put("currentAchievements",count).put("totalAchievements",rows.length())));
  own.put(title,entry);all.put(xuid,own);disk.put("completion",all);
  for(int i=0;i<games.length();i++){JSONObject g=games.getJSONObject(i);if(g.getString("titleId").equals(title)){g.put("mythic",mythic);JSONObject a=g.optJSONObject("achievement");if(a==null)a=new JSONObject();if(!legacy(g)||count>=a.optInt("currentAchievements",0)){a.put("currentAchievements",count).put("totalAchievements",rows.length());g.put("achievement",a);}}}save();}
 JSONObject selectRow(JSONArray rows,String id)throws Exception{for(int i=0;i<rows.length();i++)if(rows.getJSONObject(i).getString("id").equals(id))return rows.getJSONObject(i);throw new Exception("Achievement is no longer in this title.");}
 void send(JSONObject game,JSONObject row)throws Exception{send(game,row,null);}
 void send(JSONObject game,JSONObject row,String owner)throws Exception{if(owner==null?!foreground:!sessionAllowed())throw new Exception("Session paused; action was not sent.");if(legacy(game))throw new Exception("Legacy achievements are read-only.");if(row.optBoolean("eventBased"))maybeMintEventToken(false);String reason=row.optString("unavailable");if(row.optBoolean("eventBased")&&"Import an event token first.".equals(reason)&&account!=null&&!account.optString("eventToken").isEmpty())reason="";if(!reason.isEmpty())throw new Exception(reason);JSONObject a=auth();if(row.optBoolean("eventBased")){String issued=EventTokenLifetime.expiry(a);if(!issued.isEmpty()&&!Instant.parse(issued).isAfter(Instant.now()))throw new Exception("The event token expired. Sign in on this device to refresh it before sending an event.");}if(owner!=null)Core.sameOwner(owner,a.getString("xuid"));if(Thread.currentThread().isInterrupted())throw new InterruptedException();if(row.optBoolean("eventBased")){
  for(String payload:catalogue.payloads(game.getString("titleId"),row.getString("id"),a.getString("xuid"))){if((owner==null?!foreground:!sessionAllowed())||Thread.currentThread().isInterrupted())throw new InterruptedException();JSONObject base=new JSONObject(payload).getJSONObject("data").getJSONObject("baseData");if(!row.optString("serviceConfigId").isEmpty()&&!base.getString("serviceConfigId").equalsIgnoreCase(row.getString("serviceConfigId")))throw new Exception("Event mapping service identity differs from this edition.");sendCollector(a,payload);}
 }else{String scid=row.getString("serviceConfigId");UUID.fromString(scid);Map<String,String> headers=new HashMap<>();headers.put("User-Agent","XboxServicesAPI/2021.10.20211005.0 c");headers.put("Signature","RGFtbklHb3R0YU1ha2VUaGlzU3RyaW5nU3VwZXJMb25nSHVoLkRvbnRFdmVuS25vd1doYXRTaG91bGRCZUhlcmVEcmFmZlN0cmluZw==");try{Net.xbox("https://achievements.xboxlive.com/users/xuid("+a.getString("xuid")+")/achievements/"+scid+"/update",a.getString("authorization"),"2","POST",new JSONObject().put("action","progressUpdate").put("serviceConfigId",scid).put("titleId",game.getString("titleId")).put("userId",a.getString("xuid")).put("achievements",new JSONArray().put(new JSONObject().put("id",row.getString("id")).put("percentComplete","100"))),headers);titleUnlockDiagnostics="Title unlock succeeded for "+game.optString("name")+" (Title "+game.getString("titleId")+", achievement "+row.getString("id")+") · profile "+a.optString("loginProfile");}catch(Exception e){titleUnlockDiagnostics="Title unlock failed for "+game.optString("name")+" (Title "+game.getString("titleId")+", achievement "+row.getString("id")+"). "+safe(e)+(e instanceof Net.HttpFailure&&!((Net.HttpFailure)e).body.isEmpty()?" · Response: "+((Net.HttpFailure)e).body:"");if(e instanceof Net.HttpFailure&&((Net.HttpFailure)e).status==412&&"Microsoft browser".equals(a.optString("loginProfile")))throw new Exception("Title unlocks need the Xbox desktop sign-in profile. Switch it in Settings, sign in again, then retry.");throw e;}}}
 void sendCollector(JSONObject a,String payload)throws Exception{Map<String,String> h=new HashMap<>();h.put("Content-Type","application/x-json-stream; charset=utf-8");h.put("User-Agent","MSDW");h.put("reliability-mode","standard");h.put("Client-Id","NO_AUTH");h.put("client-version","EUTC-Windows-C++-no-10.0.22621.3296.amd64fre.ni_release.220506-1250-no");h.put("apikey","0890af88a9ed4cc886a14f5e174a2827-9de66c5e-f867-43a8-a7b8-e0ddd481cca4-7548,95c1f21d6cb047a09e7b423c1cb2222e-9965f07b-54fa-498e-9727-9e8d24dec39e-7027");h.put("authxtoken",a.getString("authorization").replaceFirst("(?i)x=[^;]+;","x=-;"));h.put("tickets","\"1\"=\""+Core.token(a.getString("eventToken"),true)+"\"");Core.collectorAck(Net.read("https://v20.events.data.microsoft.com/OneCollector/1.0/","POST",null,null,payload,h,65536));}
 JSONObject statStore()throws Exception{
  JSONObject store=disk.optJSONObject("statWrites");
  if(store==null){store=new JSONObject();disk.put("statWrites",store);}
  return store;
 }
 JSONObject writeStat(JSONObject p)throws Exception{
  String title=Core.numeric(p.getString("title")),name=p.getString("name"),value=p.getString("value").trim();
  String owner=null;
  try{
   if(!foreground)throw new Exception("Keep the app open while writing a stat.");
   JSONObject a=auth();owner=a.getString("xuid");
   long now=System.currentTimeMillis();
   if(stats.isEvent(title)){
    maybeMintEventToken(false);a=auth();Core.sameOwner(owner,a.getString("xuid"));
    if(a.optString("eventToken").isEmpty())throw new Exception("Import an event token first.");
    String issued=EventTokenLifetime.expiry(a);
    if(!issued.isEmpty()&&!Instant.parse(issued).isAfter(Instant.now()))throw new Exception("The event token expired. Sign in on this device to refresh it before sending an event.");
    for(String payload:stats.eventPayloads(a,title,name,value)){
     if(!foreground||Thread.currentThread().isInterrupted())throw new InterruptedException();
     Core.sameOwner(owner,auth().getString("xuid"));
     sendCollector(a,payload);
    }
    // Event stats often stay unconfirmed on refresh for a while; persist
    // the submitted value so the row, edit sheet and diagnostics keep it.
    Stats.recordSubmitted(statStore(),owner,title,name,value,"Submitted with metadata schema, refresh to verify",now);
    save();
    notice="Stat submitted. Refresh to verify.";
    return new JSONObject().put("name",name).put("status","Submitted, refresh to verify")
     .put("submitted",value).put("submittedAt",now).put("current",JSONObject.NULL);
   }
   JSONObject result=stats.writeTitle(a,title,name,value);
   Stats.recordSubmitted(statStore(),owner,title,name,
    result.optString("submitted",value),result.optString("status"),now);
   save();
   result.put("submittedAt",now);
   notice="Stat "+result.optString("status").toLowerCase(java.util.Locale.ROOT)+".";
   return result;
  }catch(Exception e){
   if(owner!=null){
    try{Stats.recordFailed(statStore(),owner,title,name,value,"Failed: "+safe(e),System.currentTimeMillis());save();}
    catch(Exception ignored){}
   }
   throw e;
  }
 }
 void verifyTransfer(JSONObject qr)throws Exception{if(queueGate.busy()||spoofGate.busy())throw new Exception("Pause sessions before syncing.");JSONObject t=Core.openTransfer(Core.un64(qr.getString("file")),qr.getString("key"),System.currentTimeMillis()/1000);boolean only=Core.eventOnly(t);if(only&&(account==null||!account.getString("xuid").equals(t.getString("xuid"))))throw new Exception("Sign in to the same Xbox account before event-only import.");JSONObject verified=Net.connect(only?auth().getString("authorization"):t.getString("authorization"));if(!verified.getString("xuid").equals(t.getString("xuid")))throw new Exception("Transferred account identity mismatch.");verified.put("eventToken",t.optString("kind").equals("signIn")?(account!=null&&account.optString("xuid").equals(t.getString("xuid"))?account.optString("eventToken"):""):t.optString("eventToken")).put("signInOnly",t.optString("kind").equals("signIn")).put("eventOnly",only).put("expiresAt",t.getLong("expiresAt")).put("authorizationExpiresAt",t.optString("authorizationExpiresAt")).put("loginProfile","PC transfer");pending=verified;notice="Verified "+verified.getString("gamertag")+". Confirm the import.";}
 void acceptQueue(JSONArray incoming,boolean separate,boolean replaceTitle)throws Exception{
  if(incoming.length()==0)return;
  if(separate){for(int i=0;i<queue.length();i++)if(queue.getJSONObject(i).getJSONObject("game").getString("titleId").equals(incoming.getJSONObject(0).getJSONObject("game").getString("titleId")))throw new Exception("This game is already in the current queue. Add to the end of it instead.");QueueLibrary.capture(savedQueues,new JSONArray(),incoming);notice="Saved separately; current queue unchanged.";}
  else {if(replaceTitle){String title=incoming.getJSONObject(0).getJSONObject("game").getString("titleId");JSONArray retained=new JSONArray();for(int i=0;i<queue.length();i++)if(!queue.getJSONObject(i).getJSONObject("game").getString("titleId").equals(title))retained.put(queue.getJSONObject(i));queue=retained;}queue=QueueLibrary.append(queue,incoming);notice="Queue saved. Review before starting.";}save();
 }
 void pause(){try{if(nextAt>0)for(int i=0;i<queue.length();i++){JSONObject item=queue.getJSONObject(i);if("Waiting".equals(item.optString("status"))){item.put("remainingDelay",Math.max(0,(nextAt-System.currentTimeMillis())/1000));break;}}}catch(Exception ignored){}queueGate.pause();queueRunning=false;nextAt=0;if(queueJob!=null)queueJob.cancel(true);try{save();}catch(Exception ignored){}}
 void keepAwake(){SessionService.refresh(this);}
 boolean sessionAllowed(){return foreground||(backgroundReady&&prefs.optBoolean("backgroundSessions",true));}
 void background(){foreground=false;if(!backgroundReady||!prefs.optBoolean("backgroundSessions",true)){pause();if(spoofRunning)stopSpoof();}push();}
 void launch(Class<?> type,int request){main.post(()->{MainActivity ui=screen.get();if(ui!=null)ui.startActivityForResult(new Intent(ui,type),request);});}
 void requestNotifications(){main.post(()->{MainActivity ui=screen.get();if(ui!=null&&Build.VERSION.SDK_INT>=33)ui.requestPermissions(new String[]{android.Manifest.permission.POST_NOTIFICATIONS},30);});}
 void startQueue()throws Exception{
  if(queueGate.busy()||!foreground||queue.length()==0)throw new Exception("Load a queue and start it while the app is open.");
  if(prefs.optBoolean("stopOnFailure",true))for(int i=0;i<queue.length();i++){String status=queue.getJSONObject(i).optString("status","Waiting");if(QueuePolicy.review(status)&&!QueuePolicy.pendingVerification(status))throw new Exception("Review the failed achievement, then choose Retry or Skip before resuming.");if(status.equals("Waiting"))break;}
  String queueOwner=auth().getString("xuid");SessionService.ensure(this);long run=queueGate.start();queueRunning=true;queueStarted=System.currentTimeMillis();keepAwake();
  queueJob=sessions.submit(()->{if(!queueGate.begin(run))return;try{
   for(int i=0;i<queue.length()&&queueGate.running(run)&&sessionAllowed();i++){
    JSONObject item=queue.getJSONObject(i);String status=item.optString("status","Waiting");
    if(QueuePolicy.action(status,prefs.optBoolean("stopOnFailure",true))==2){notice="Review "+item.optString("name")+" before resuming.";break;}
    if(QueuePolicy.action(status,prefs.optBoolean("stopOnFailure",true))==3)continue;boolean submitted=QueuePolicy.pendingVerification(status);
    nextQueueName=item.getString("name");nextQueueGame=item.getJSONObject("game").getString("name");
    try{
     if(QueuePolicy.pendingVerification(status)){item.put("status","Accepted");save();continue;}
     long seconds=Math.max(0,Math.min(31536000,item.optLong("remainingDelay",item.optLong("delay",60))));nextAt=System.currentTimeMillis()+seconds*1000;save();push();
     while(queueGate.running(run)&&nextAt>System.currentTimeMillis()){item.put("remainingDelay",Math.max(0,(nextAt-System.currentTimeMillis())/1000));save();Thread.sleep(Math.min(10000,Math.max(1,nextAt-System.currentTimeMillis())));}
     if(!queueGate.running(run)||!sessionAllowed())break;
     nextAt=0;push();
     JSONObject game=item.getJSONObject("game"),row=selectRow(rows(game,auth().getString("xuid")),item.getString("achievementId"));
     if(unlocked(row)){item.put("status","Already unlocked");save();continue;}
     item.remove("remainingDelay");item.put("status","Submitting");nextAt=0;save();push();submitted=true;send(game,row,queueOwner);item.put("status","Accepted — awaiting Xbox verification");save();item.put("status","Accepted");save();
    }catch(InterruptedException e){if(submitted){item.put("status","Unconfirmed — interrupted; check Xbox progress");notice=nextQueueName+": request outcome needs review.";if(prefs.optBoolean("notifyFailure",true))notifyUser("Auto Unlock needs attention",notice);}break;
    }catch(Exception e){if(submitted){item.put("status","Unconfirmed — submission needs Xbox verification");notice=nextQueueName+": unlock unconfirmed; queue paused.";nextAt=0;save();break;}boolean confirmed=false;if(submitted&&QueuePolicy.transientFailure(e)){try{JSONObject fresh=selectRow(rows(item.getJSONObject("game"),queueOwner),item.getString("achievementId"));confirmed=unlocked(fresh);}catch(Exception ignored){}}
     item.put("status",confirmed?"Confirmed unlocked after connection interruption":submitted&&QueuePolicy.transientFailure(e)?"Unconfirmed — connection interrupted; refresh before retrying":"Failed: "+safe(e));nextAt=0;save();
     if(!confirmed){notice=nextQueueName+": "+item.getString("status");if(prefs.optBoolean("notifyFailure",true))notifyUser("Auto Unlock needs attention",notice);if(prefs.optBoolean("stopOnFailure",true))break;}
    }
   }
   boolean done=true;for(int x=0;x<queue.length();x++)if(!QueuePolicy.terminal(queue.getJSONObject(x).optString("status")))done=false;
   if(done&&prefs.optBoolean("notifyComplete",true))notifyUser("Auto Unlock finished","Queue finished. Confirmed and explicitly skipped entries processed.");
  }catch(Exception e){notice=safe(e);}finally{queueRunning=false;queueStarted=0;nextAt=0;nextQueueName="";nextQueueGame="";queueGate.finish(run);keepAwake();try{save();}catch(Exception ignored){}push();}});
 }
 void transferFile(boolean exporting)throws Exception{
  if(queueGate.busy())throw new Exception("Pause Auto Unlock before transferring queues.");auth();save();
  main.post(()->{MainActivity ui=screen.get();if(ui!=null)ui.queueFile(exporting);});
 }
 void importEventPack(String text)throws Exception{
  if(queueGate.busy())throw new Exception("Pause Auto Unlock before importing event data.");
  if(Core.utf(text).length>32*1024*1024)throw new Exception("Event pack exceeds 32 MB.");
  JSONObject before=catalogue.synced;
  try{int count=catalogue.merge(new JSONObject(text));save();notice="Imported "+count+" new titles from event pack (Testing). Existing mappings retained.";}
  catch(Exception e){catalogue.synced=before;throw new Exception("Could not import event pack. Choose a JSON pack containing templates and mappings. Existing data retained.");}
 }
 void importQueues(String text)throws Exception{
  if(queueGate.busy())throw new Exception("Pause Auto Unlock before importing queues.");String owner=auth().getString("xuid");JSONObject value=QueueTransfer.parse(text,owner),staged=new JSONObject();JSONArray transfers=value.getJSONArray("games");
  for(int g=0;g<transfers.length();g++){JSONObject transfer=transfers.getJSONObject(g);String title=transfer.getString("titleId");for(int i=0;i<queue.length();i++)if(queue.getJSONObject(i).getJSONObject("game").getString("titleId").equals(title))throw new Exception("This transfer includes a game in your active queue. Load a different saved game before importing; current progress was retained.");JSONObject game=lookup(title);JSONArray fresh=rows(game,owner),source=transfer.getJSONArray("items"),items=new JSONArray();for(int i=0;i<source.length();i++){JSONObject old=source.getJSONObject(i),row=selectRow(fresh,old.getString("achievementId"));if(!row.getString("name").equalsIgnoreCase(old.getString("name")))throw new Exception("Achievement name or edition differs; import cancelled.");JSONObject item=new JSONObject().put("game",game).put("achievementId",row.getString("id")).put("name",row.getString("name")).put("description",row.optString("description",row.optString("lockedDescription"))).put("delay",old.getDouble("delaySeconds")).put("status",QueueTransfer.importedStatus(old.getString("status"),unlocked(row)));if(!old.isNull("remainingDelaySeconds"))item.put("remainingDelay",old.getDouble("remainingDelaySeconds"));items.put(item);}QueueLibrary.capture(staged,new JSONArray(),items);}
  Core.sameOwner(owner,auth().getString("xuid"));for(Iterator<String> it=staged.keys();it.hasNext();){String id=it.next();savedQueues.put(id,staged.get(id));}save();notice="Imported "+transfers.length()+" saved queues. Load and review before starting.";
 }
 void startSpoof(String title)throws Exception{
  if(spoofGate.busy()||!foreground)throw new Exception("Wait for the previous spoof to finish, then start while the app is open.");
  Core.numeric(title);JSONObject initial=auth();String owner=initial.getString("xuid");SessionService.ensure(this);long generation=spoofGate.start();
  spoofRunning=true;spoofTitle=title;spoofStatus="Sending heartbeat…";keepAwake();
  spoofJob=sessions.submit(()->{if(!spoofGate.begin(generation))return;JSONObject cleanup=initial;boolean sent=false;try{
   while(spoofGate.running(generation)&&sessionAllowed()){JSONObject active=auth();Core.sameOwner(owner,active.getString("xuid"));if(Thread.currentThread().isInterrupted())throw new InterruptedException();heartbeat(active,title);cleanup=active;sent=true;if(spoofStarted==0)spoofStarted=System.currentTimeMillis();spoofStatus="Heartbeat accepted";push();Thread.sleep(240000);}
  }catch(InterruptedException ignored){}catch(Exception e){spoofStatus=safe(e);if(prefs.optBoolean("stopOnSpoofFailure",true))pause();if(prefs.optBoolean("notifySpoofFailure",true))notifyUser("Title spoofing stopped",spoofStatus);
  }finally{Thread.interrupted();try{if(!preview&&sent)Net.presence(cleanup,null);}catch(Exception ignored){}spoofRunning=false;spoofStarted=0;spoofGate.finish(generation);keepAwake();push();}});
 }
 boolean verifyQueueItem(JSONObject item,String owner,long run)throws Exception{
  item.put("status","Verifying — accepted request");nextAt=0;save();push();
  QueueVerification.Result result=QueueVerification.verify(()->{
   Core.sameOwner(owner,auth().getString("xuid"));
   JSONObject row=selectRow(rows(item.getJSONObject("game"),owner),item.getString("achievementId"));
   Core.sameOwner(owner,auth().getString("xuid"));return row;
  },()->queueGate.running(run)&&sessionAllowed(),Thread::sleep);
  item.put("status",result.confirmed?"Confirmed unlocked":"Unconfirmed — "+result.progress);save();push();
  if(!result.confirmed){notice=item.optString("name")+": unlock unconfirmed. Queue paused; resume checks progress without resending.";if(prefs.optBoolean("notifyFailure",true))notifyUser("Auto Unlock needs attention",notice);}
  return true;
 }
 void heartbeat(JSONObject active,String title)throws Exception{for(int attempt=0;;attempt++){try{Net.presence(active,title);return;}catch(Exception e){if(attempt>=2||!QueuePolicy.transientFailure(e))throw e;Thread.sleep(2000L*(attempt+1));}}}
 void stopSpoof(){spoofGate.pause();spoofRunning=false;spoofStarted=0;if(spoofJob!=null)spoofJob.cancel(true);spoofStatus="Stopped";keepAwake();push();}
 void notifyUser(String title,String message){main.post(()->{NotificationManager n=getSystemService(NotificationManager.class);n.createNotificationChannel(new NotificationChannel("labs","Gamerscore Labs",NotificationManager.IMPORTANCE_DEFAULT));PendingIntent open=PendingIntent.getActivity(this,0,new Intent(this,MainActivity.class),PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);try{n.notify((int)(System.currentTimeMillis()%Integer.MAX_VALUE),new Notification.Builder(this,"labs").setSmallIcon(android.R.drawable.star_on).setContentTitle(title).setContentText(message).setContentIntent(open).setAutoCancel(true).build());}catch(SecurityException ignored){}});}
 Object handle(String action,JSONObject p)throws Exception{
  if(action.equals("rendered")&&preview){try(FileOutputStream marker=openFileOutput("preview-rendered.json",MODE_PRIVATE)){marker.write(Core.utf(p.toString()));}return new JSONObject();}
  if(action.equals("state")){JSONObject value=publicState(true);MainActivity ui=screen.get();if(ui!=null&&ui.getIntent().hasExtra("widgetPage"))value.put("startPage",ui.getIntent().getStringExtra("widgetPage"));return value;}if(action.equals("runtime"))return publicState(false);
  if(preview){if(action.equals("achievements"))return new JSONObject().put("game",games.getJSONObject(1)).put("rows",new JSONArray().put(new JSONObject().put("id","1").put("name","First steps").put("lockedDescription","Complete the first mission.").put("pack","Base game").put("unavailable","").put("isUnlocked",false)));throw new Exception("Offline preview: network and account actions are disabled.");}
  switch(action){
   case "findTitles":{TitleSearch.SearchResult search=TitleSearch.searchResults(p.getString("query"));JSONArray matches=search.items;for(int i=0;i<matches.length();i++){JSONObject g=matches.getJSONObject(i);String tid=g.getString("titleId");int rank=catalogue.hasEventData(tid)?0:catalogue.hasKnownAchievements(tid)?1:legacy(g)?3:2;g.put("rank",rank);g.put("underConstruction",catalogue.underConstruction(tid));foundTitles.put(tid,g);if(foundTitles.size()>512)foundTitles.remove(foundTitles.keySet().iterator().next());}return new JSONObject().put("results",matches).put("partial",search.partial);}
   case "refresh":refresh();return publicState(true);
   case "scan":launch(ScanActivity.class,20);return new JSONObject();
   case "login":{boolean desktop=p.optBoolean("desktop",true);main.post(()->{MainActivity ui=screen.get();if(ui!=null)ui.startActivityForResult(new Intent(ui,LoginActivity.class).putExtra("desktop",desktop),21);});return new JSONObject();}
   case "open360":launch(Xbox360Activity.class,23);return new JSONObject();
   case "manual":replaceAccount(Net.connect(p.getString("authorization")));notice="Account connected.";refresh();return publicState(true);
   case "disconnect":if(queueGate.busy()||spoofGate.busy())throw new Exception("Stop sessions first.");save();account=null;eventTokenProbeStatus="";games=new JSONArray();queue=new JSONArray();pending=null;save();return publicState(true);
   case "testMobileEventToken":{
    if(!foreground||queueGate.busy()||spoofGate.busy())throw new Exception("Keep the app open and stop active sessions before this test.");
    try{maybeMintEventToken(true);}catch(MobileEventTokens.Failure e){eventTokenProbeStatus=e.getMessage();}
    catch(Exception e){eventTokenProbeStatus="Mobile event-token request could not complete. Existing event token retained.";}
    notice=eventTokenProbeStatus;return publicState(true);
   }
   case "saveToken":if(queueGate.busy())throw new Exception("Pause queue first.");auth();account.put("eventToken",Core.token(p.getString("token"),true));save();return publicState(true);
   case "clearToken":if(queueGate.busy())throw new Exception("Pause queue first.");auth();account.put("eventToken","");save();return publicState(true);
   case "confirmPC":{if(pending==null||pending.getLong("expiresAt")<=System.currentTimeMillis()/1000)throw new Exception("Transfer expired. Scan fresh codes.");boolean only=p.optBoolean("eventOnly");if(pending.optBoolean("eventOnly")&&!only)throw new Exception("This transfer contains only an event token.");if(only){if(pending.optBoolean("signInOnly"))throw new Exception("This QR contains sign-in only.");if(account==null||!account.getString("xuid").equals(pending.getString("xuid")))throw new Exception("Event import requires the same account.");account.put("eventToken",pending.getString("eventToken"));save();}else{JSONObject a=new JSONObject(pending.toString());a.remove("eventOnly");a.remove("expiresAt");replaceAccount(a);}pending=null;notice="PC sync complete.";if(!only&&prefs.optBoolean("autoRefresh",true))refresh();return publicState(true);}
   case "cancelPC":pending=null;return publicState(true);
   case "achievements":{JSONObject g=lookup(p.getString("title"));JSONArray r=rows(g,auth().getString("xuid"));boolean inLibrary=false;for(int i=0;i<games.length();i++)if(games.getJSONObject(i).getString("titleId").equals(g.getString("titleId")))inLibrary=true;if(!inLibrary)g=TitleSearch.progress(g,r);completion(g,r);return new JSONObject().put("game",g).put("rows",r);}
   case "importBackground":{main.post(()->{MainActivity ui=screen.get();if(ui!=null)ui.backgroundFile();});return new JSONObject();}
   case "lookup":{JSONObject g=lookup(p.getString("title"));Double minutes=null;try{minutes=Net.minutes(auth(),g.getString("titleId"));playtimeDiagnostics=minutes==null?"Xbox returned no MinutesPlayed for Title "+g.getString("titleId")+"; Time played not confirmed.":"MinutesPlayed "+Math.round(minutes)+" for Title "+g.getString("titleId")+".";}catch(Exception e){playtimeDiagnostics="MinutesPlayed fetch failed for Title "+g.getString("titleId")+". "+safe(e);}return new JSONObject().put("game",g).put("minutes",minutes==null?JSONObject.NULL:minutes).put("hours",minutes==null?JSONObject.NULL:minutes/60.0);}
   case "unlock":{if(queueGate.busy())throw new Exception("Pause Auto Unlock before sending selected achievements.");JSONObject g=lookup(p.getString("title"));JSONArray r=rows(g,auth().getString("xuid")),ids=p.getJSONArray("ids");ExecutorService batch=Executors.newFixedThreadPool(3);List<Future<String>> results=new ArrayList<>();Set<String> unique=new HashSet<>();try{for(int i=0;i<ids.length();i++){String id=ids.getString(i);if(!unique.add(id))continue;JSONObject row=selectRow(r,id);results.add(batch.submit(()->{try{send(g,row);return "";}catch(Exception e){return row.optString("name")+": request not confirmed — "+safe(e);}}));}List<String> errors=new ArrayList<>();for(Future<String> result:results){String error=result.get();if(!error.isEmpty())errors.add(error);}notice=errors.isEmpty()?"Sent "+results.size()+" actions together. Refresh to verify progress.":String.join("\n",errors)+"\nRefresh progress before retrying.";}finally{batch.shutdownNow();}return new JSONObject().put("message",notice);}
   case "addWidget":main.post(()->{MainActivity ui=screen.get();if(ui!=null)SessionWidget.pin(ui);});return new JSONObject();
   case "exportQueueQR":case "scanQueueQR":{if(queueGate.busy())throw new Exception("Pause Auto Unlock first.");auth();save();boolean exporting=action.equals("exportQueueQR");java.util.ArrayList<String> frames=exporting?QueueQR.frames(QueueTransfer.export(account.getString("xuid"),savedQueues),account.getString("xuid")):null;main.post(()->{MainActivity ui=screen.get();if(ui!=null)ui.queueQr(exporting,frames);});return new JSONObject();}
   case "exportQueues":transferFile(true);return new JSONObject();
   case "importEvents":if(queueGate.busy())throw new Exception("Pause Auto Unlock before importing event data.");main.post(()->{MainActivity ui=screen.get();if(ui!=null)ui.eventPackFile();});return new JSONObject();
   case "importQueues":transferFile(false);return new JSONObject();
   case "enqueue":{if(queueGate.busy())throw new Exception("Pause queue before editing.");JSONObject g=lookup(p.getString("title"));JSONArray incoming=new JSONArray();JSONArray own=rows(g,auth().getString("xuid")),ids=p.getJSONArray("ids");for(int i=0;i<ids.length();i++){JSONObject row=selectRow(own,ids.getString(i));if(!row.optString("unavailable").isEmpty()||unlocked(row))continue;boolean exists=false;for(int q=0;q<queue.length();q++)if(queue.getJSONObject(q).getJSONObject("game").getString("titleId").equals(g.getString("titleId"))&&queue.getJSONObject(q).getString("achievementId").equals(row.getString("id")))exists=true;if(!exists||p.optBoolean("separate"))incoming.put(new JSONObject().put("game",g).put("achievementId",row.getString("id")).put("name",row.getString("name")).put("description",row.optString("description",row.optString("lockedDescription"))).put("delay",Math.max(0,Math.min(31536000,row.optLong("_delay",prefs.optLong("delay",60))))).put("status","Waiting"));}acceptQueue(incoming,p.optBoolean("separate"),false);return publicState(true);}
   case "reference":{if(queueGate.busy())throw new Exception("Pause before building the queue.");JSONObject g=lookup(p.getString("title")),a=auth();String tag=p.getString("gamertag").trim();if(tag.isEmpty()||tag.length()>64)throw new Exception("Enter a gamertag.");JSONObject profile=Net.xbox("https://profile.xboxlive.com/users/gt("+Net.enc(tag)+")/profile/settings?settings=Gamertag",a.getString("authorization"),"2","GET",null).getJSONArray("profileUsers").getJSONObject(0);JSONArray other=rows(g,Core.numeric(profile.getString("id"))),own=rows(g,a.getString("xuid"));List<JSONObject> ordered=new ArrayList<>();for(int i=0;i<other.length();i++){JSONObject row=other.getJSONObject(i);if(!unlocked(row))continue;try{JSONObject fresh=selectRow(own,row.getString("id"));if(!fresh.optString("name").equalsIgnoreCase(row.optString("name"))||!fresh.optString("serviceConfigId").equals(row.optString("serviceConfigId"))||unlocked(fresh)||!fresh.optString("unavailable").isEmpty())continue;JSONObject progression=row.optJSONObject("progression");String stamp=progression==null?row.optString("timeUnlocked"):progression.optString("timeUnlocked");long time=Instant.parse(stamp).toEpochMilli();if(time<946684800000L)continue;ordered.add(new JSONObject().put("row",fresh).put("time",time));}catch(Exception ignored){}}ordered.sort(Comparator.comparingLong(x->x.optLong("time")));if(ordered.isEmpty())throw new Exception("No matching locked achievements with reference times. Queue retained.");long previous=0;JSONArray replacement=new JSONArray();for(JSONObject item:ordered){JSONObject row=item.getJSONObject("row");long time=item.getLong("time"),delay=previous==0?0:Math.max(0,Math.min(31536000,(time-previous)/1000));replacement.put(new JSONObject().put("game",g).put("achievementId",row.getString("id")).put("name",row.getString("name")).put("description",row.optString("description",row.optString("lockedDescription"))).put("delay",delay).put("status","Waiting"));previous=time;}acceptQueue(replacement,p.optBoolean("separate"),true);notice=p.optBoolean("separate")?"Reference queue saved separately.":"Reference queue loaded. Review delays before starting.";return publicState(true);}
   case "editQueue":{if(queueGate.busy())throw new Exception("Pause before editing.");int index=QueueLibrary.find(queue,p.getString("id"));if(index<0||index>=queue.length())throw new Exception("Queue item missing.");if(p.optBoolean("remove"))queue.remove(index);else if(p.has("status")){String status=p.getString("status");if(!status.equals("Waiting")&&!status.equals("Skipped by user"))throw new Exception("Invalid queue action.");queue.getJSONObject(index).put("status",status.equals("Waiting")&&QueuePolicy.pendingVerification(queue.getJSONObject(index).optString("status"))?"Unconfirmed — awaiting Xbox verification":status).remove("remainingDelay");}else {queue.getJSONObject(index).put("delay",Math.max(30,Math.min(31536000,p.getDouble("delay"))));queue.getJSONObject(index).remove("remainingDelay");}save();return publicState(true);}
   case "removeCompleted":{if(queueGate.busy())throw new Exception("Pause first.");JSONArray next=new JSONArray();Map<String,JSONArray> loaded=new HashMap<>();for(int i=0;i<queue.length();i++){JSONObject item=queue.getJSONObject(i),g=item.getJSONObject("game");String id=g.getString("titleId");if(!loaded.containsKey(id))loaded.put(id,rows(g,auth().getString("xuid")));if(!unlocked(selectRow(loaded.get(id),item.getString("achievementId"))))next.put(item);}queue=next;save();return publicState(true);}
   case "openGameSession":{
    auth();if(queueGate.busy()||spoofRunning)throw new Exception("Stop active sessions before changing games.");
    String title=Core.numeric(p.getString("title"));
    if(QueueLibrary.shouldRestore(savedQueues,queue,title,queueGate.busy()||spoofRunning)){
     JSONArray items=QueueLibrary.restore(savedQueues.getJSONObject(title));save();queue=items;previousQueue=new JSONArray();save();
     notice="Saved game loaded. Review and press Start when ready.";
    }
    return publicState(true);
   }
   case "loadGameQueue":{if(queueGate.busy())throw new Exception("Pause before loading a saved queue.");String title=Core.numeric(p.getString("title"));JSONArray items=QueueLibrary.restore(savedQueues.getJSONObject(title));save();if(!p.optBoolean("append")){queue=new JSONArray();previousQueue=new JSONArray();}queue=QueueLibrary.append(queue,items);save();notice="Saved game loaded. Review and press Start when ready.";return publicState(true);}
   case "confirmDeleteGameQueue":{
    if(queueGate.busy()||account==null)throw new Exception("Sign in and pause Auto Unlock first.");String title=Core.numeric(p.getString("title")),owner=account.getString("xuid"),name=savedQueues.getJSONObject(title).optString("name","Game");
    main.post(()->{MainActivity ui=screen.get();if(ui!=null)ui.confirmDeleteGameQueue(title,name,owner);});return new JSONObject();
   }
   case "deleteGameQueue":{
    if(queueGate.busy())throw new Exception("Pause Auto Unlock before deleting saved queues.");
    if(account==null||!account.getString("xuid").equals(p.getString("owner")))throw new Exception("The signed-in account changed. Choose the queue again.");String title=Core.numeric(p.getString("title"));
    if(!savedQueues.has(title))throw new Exception("Saved queue no longer exists.");save();
    JSONObject beforeSaved=new JSONObject(savedQueues.toString());JSONArray beforeQueue=QueueLibrary.copy(queue),beforePrevious=QueueLibrary.copy(previousQueue);
    try{queue=QueueLibrary.deleteGame(savedQueues,queue,title);previousQueue=QueueLibrary.copy(queue);save();}
    catch(Exception error){savedQueues=beforeSaved;queue=beforeQueue;previousQueue=beforePrevious;throw error;}
    notice="Saved game queue deleted, including its loaded items. Other games were retained.";return publicState(true);
   }
   case "saveQueue":save();return publicState(true);
   case "queueStart":startQueue();return publicState(true);
   case "queuePause":pause();keepAwake();return publicState(true);
   case "spoofStart":startSpoof(p.getString("title"));return publicState(true);
   case "spoofStop":stopSpoof();return publicState(true);
   case "prefs":prefs=p;if(!foreground&&!prefs.optBoolean("backgroundSessions",true)){pause();stopSpoof();}save();return publicState(true);
   case "notifications":requestNotifications();return new JSONObject();
   case "events":{int n=catalogue.sync();notice="Event catalog revision "+catalogue.revision+": "+n+" titles with mobile event data.";return publicState(true);}
   case "scanCompletion":{for(int i=0;i<games.length();i++){JSONObject g=games.getJSONObject(i);JSONArray r=rows(g,auth().getString("xuid"));completion(g,r);notice="Scanned "+(i+1)+" / "+games.length();push();if(!foreground)break;}return publicState(true);}
   case "diagnostics":{JSONObject a=account;StringBuilder r=new StringBuilder();
    r.append("Gamerscore Labs diagnostics\n");
    r.append("App version: ").append(BuildConfig.VERSION_NAME).append(" (").append(BuildConfig.VERSION_CODE).append(")\n");
    r.append("Android: ").append(Build.VERSION.RELEASE).append(" (API ").append(Build.VERSION.SDK_INT).append(")\n\n");
    r.append("Account: ").append(a==null?"Not connected":a.optString("gamertag")).append("\n");
    r.append("Sign-in profile: ").append(a==null?"None":a.optString("loginProfile","Manual / none")).append("\n");
    if(a!=null)r.append(Core.tokenClaimsLine(a.optString("authorization"),a.optString("loginProfile","Manual / none"))).append("\n");
    r.append("Event token: ").append(a==null||a.optString("eventToken").isEmpty()?"None saved":"Saved, expiry "+(EventTokenLifetime.expiry(a)==null?"unknown":EventTokenLifetime.expiry(a))).append("\n\n");
    r.append("Catalog revision: ").append(catalogue.revision).append(", ").append(catalogue.ready()).append(" titles with event data\n");
    r.append("Stats catalog revision: ").append(stats==null?0:stats.revision).append("\n");
    r.append(Stats.diagnosticsLines(disk.optJSONObject("statWrites"),a==null?"":a.optString("xuid")));
    if(!playtimeDiagnostics.isEmpty())r.append("Playtime: ").append(playtimeDiagnostics).append("\n");
    if(!titleUnlockDiagnostics.isEmpty())r.append("Title unlock: ").append(titleUnlockDiagnostics).append("\n");
    r.append("Event token status: ").append(eventTokenProbeStatus.isEmpty()?"No status yet":eventTokenProbeStatus).append("\n");
    r.append("Spoofing: ").append(spoofStatus).append("\n");
    r.append("Queue: ").append(queueRunning?"Running":"Stopped").append(", ").append(queue.length()).append(" items\n");
    r.append("Library: ").append(games.length()).append(" games\n");
    r.append("Notice: ").append(notice).append("\n");
    return new JSONObject().put("report",r.toString());}
   case "gamerpicCatalog":return new JSONObject().put("titles",new JSONArray(catalogue.asset("gamerpic-catalog.json")));
   case "setGamerpic":return Tools.setGamerpic(auth(),p.getString("title"),p.getString("pic"));
   case "gamerpicLookup":return Tools.gamerpicLookup(auth(),p.getString("gamertag"));
   case "copyGamerpic":return Tools.copyGamerpic(auth(),p.getString("gamertag"));
   case "profileLoad":return Tools.profileText(auth());
   case "profileSave":return Tools.profileSave(auth(),p.optString("bio"),p.optString("location"));
   case "profilePreview":return Tools.copiedProfile(auth(),p.getString("gamertag"));
   case "profileCopy":return Tools.copyProfile(auth(),p.getString("gamertag"));
   case "identityLookup":return Tools.identityLookup(auth(),p.getString("query"));
   case "storeConvert":return Tools.storeConvert(p.getString("query"),p.optBoolean("byProduct",true));
   case "followSearch":return Tools.followSearch(auth(),p.getString("gamertag"));
   case "followSet":return Tools.followSet(auth(),p.getString("xuid"),p.optBoolean("follow"));
   case "socialCount":return Tools.socialCount(auth(),p.getString("list"));
   case "socialPage":return Tools.socialPage(auth(),p.getString("list"),p.optInt("skip",0));
   case "socialRemoveOne":return Tools.socialRemoveOne(auth(),p.getString("list"),p.getString("xuid"));
   case "socialRemoveAll":return Tools.socialRemoveAll(auth(),p.getString("list"));
   case "titleList":return Tools.titleList(auth(),p.optString("xuid"));
   case "lfgSearch":{String scid=p.optString("scid");if(scid.trim().isEmpty())scid=Tools.serviceConfigID(auth(),p.getString("title"));JSONObject found=Tools.lfgSearch(auth(),scid);found.put("scid",scid);return found;}
   case "lfgCreate":{String scid=p.optString("scid");if(scid.trim().isEmpty())scid=Tools.serviceConfigID(auth(),p.getString("title"));return Tools.lfgCreate(auth(),scid,p.getString("description"));}
   case "lfgDelete":return Tools.lfgDelete(auth(),p.getJSONObject("post"));
   case "statsLoad":case "statsRefresh":{JSONObject a=auth();String title=Core.numeric(p.getString("title"));JSONObject loaded=stats.load(a,title,action.equals("statsRefresh"));statsDiagnostics=loaded.optString("diagnostics");if(Stats.applyPending(statStore(),a.getString("xuid"),title,loaded))save();return loaded;}
   case "statsWrite":return writeStat(p);
   default:throw new Exception("Unknown app action.");
  }
 }

}
