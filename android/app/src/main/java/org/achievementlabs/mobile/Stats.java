package org.achievementlabs.mobile;
import android.content.Context;
import org.json.*;
import java.io.File;
import java.time.Instant;
import java.util.*;
import java.util.regex.*;
// Dormant stat data and writes (editing proven not to take 2026-12-16; UI removed). Definitions come only from the signed v1 catalog
// (mobile-catalog/v1): the manifest is verified with the same catalog key as
// mobile/v2 (CatalogFeed.verify), each title bundle is checked against the signed
// manifest entry (sha256 and size), and both are cached in the app files dir, bundles
// keyed by their sha256. Event-based stats are sent through the existing collector
// path in SessionEngine; title-based stats are discovered from userstats and written
// through statswrite. Errors are short and plain: no raw server text reaches the UI.
final class Stats {
 interface Xbox { JSONObject call(String url,String auth,String version,String method,JSONObject body)throws Exception; }
 static final String ROOT="/mobile-catalog/v1/",BASE="https://xannie12.github.io"+ROOT;
 static final String MANIFEST=BASE+"manifest.json",SIGNATURE=MANIFEST+".sig";
 static final int MANIFEST_LIMIT=8*1024*1024,BUNDLE_LIMIT=8*1024*1024,MAX_TITLES=20000,MAX_STATS=5000;
 static final long MANIFEST_MAX_AGE=3600000L;
 static final Pattern PATH=Pattern.compile("titles/([0-9]{1,10})\\.([0-9a-f]{12})\\.json");
 static final Pattern REQUEST=Pattern.compile("Request([0-9]{1,2})",Pattern.CASE_INSENSITIVE);

 final File folder;final Catalogue.Fetch fetch;final Xbox xbox;final Object lock=new Object();
 JSONObject manifest;int revision=0;long manifestAt=0;

 Stats(File folder,Catalogue.Fetch fetch,Xbox xbox){this.folder=folder;this.fetch=fetch;this.xbox=xbox;}
 Stats(Context context){
  this(new File(context.getFilesDir(),"stats"),
   (url,limit)->Net.raw(url,"GET",null,null,null,null,limit),
   (url,auth,version,method,body)->Net.xbox(url,auth,version,method,body));
 }

 static Exception plain(String message){return new Exception(message);}
 static Exception httpPlain(Net.HttpFailure e){
  if(e.status==401||e.status==403)return plain("Xbox sign-in was not accepted. Sign in again, then retry.");
  if(e.status==429)return plain("Xbox is rate limiting requests. Wait, then retry.");
  return plain("Xbox did not accept the request. Retry later.");
 }

 // ---- signed v1 catalog -------------------------------------------------

 // Verifies and validates a v1 manifest. minimumRevision rejects a rollback.
 static JSONObject parseManifest(byte[] data,byte[] signature,int minimumRevision)throws Exception{
  if(data.length>MANIFEST_LIMIT||signature.length>CatalogFeed.SIGNATURE_LIMIT)
   throw plain("Stats catalog exceeds its size limit.");
  if(!CatalogFeed.verify(data,signature))
   throw plain("Stats catalog signature is invalid. Existing stats data retained.");
  JSONObject j;
  try{j=new JSONObject(Core.text(data));}catch(JSONException e){throw plain("Stats catalog could not be read.");}
  if(j.optInt("schema",0)!=1)throw plain("Unsupported stats catalog. Update the app.");
  int rev=j.optInt("revision",-1);
  if(rev<0)throw plain("Stats catalog could not be read.");
  if(rev<minimumRevision)throw plain("Stats catalog is older than the installed one. Existing stats data retained.");
  // Editable stats live in bundles under both manifest sections; merge
  // them by title id, with the statsTitles entry winning a duplicate.
  JSONObject entries=entries(j);
  if(entries.length()>MAX_TITLES)throw plain("Stats catalog limit exceeded.");
  for(Iterator<String> it=entries.keys();it.hasNext();){
   String id=it.next();JSONObject e=entries.optJSONObject(id);
   if(e==null||!id.matches("[0-9]{1,10}"))throw plain("Invalid stats catalog title.");
   Matcher m=PATH.matcher(e.optString("path"));String sha=e.optString("sha256");int size=e.optInt("size",0);
   if(!m.matches()||!m.group(1).equals(id)||!CatalogFeed.HEX.matcher(sha).matches()
    ||!sha.startsWith(m.group(2))||size<1||size>BUNDLE_LIMIT)
    throw plain("Invalid stats catalog title.");
  }
  return j;
 }

 // Both manifest sections merged by title id; statsTitles wins duplicates.
 static JSONObject entries(JSONObject manifest)throws Exception{
  JSONObject merged=new JSONObject();
  for(String section:new String[]{"titles","statsTitles"}){
   if(!manifest.has(section)||manifest.isNull(section))continue;
   JSONObject titles=manifest.optJSONObject(section);
   if(titles==null)throw plain("Invalid stats catalog title.");
   for(Iterator<String> it=titles.keys();it.hasNext();){
    String id=it.next();merged.put(id,titles.opt(id));
   }
  }
  return merged;
 }

 JSONObject cachedManifest(){
  try{
   File m=new File(folder,"manifest.json"),s=new File(folder,"manifest.json.sig");
   if(!m.exists()||!s.exists())return null;
   JSONObject j=parseManifest(Catalogue.read(m),Catalogue.read(s),0);
   manifestAt=m.lastModified();
   return j;
  }catch(Exception e){return null;}
 }

 // Fresh manifest when forced, missing, or older than an hour; the verified cache
 // is the fallback so a supported game still opens offline.
 JSONObject manifest(boolean force)throws Exception{
  synchronized(lock){
   if(manifest==null){
    manifest=cachedManifest();
    if(manifest!=null)revision=manifest.optInt("revision",0);
   }
   boolean stale=manifest==null||System.currentTimeMillis()-manifestAt>MANIFEST_MAX_AGE;
   if(!force&&!stale)return manifest;
   try{
    byte[] data=fetch.get(MANIFEST,MANIFEST_LIMIT),signature=fetch.get(SIGNATURE,CatalogFeed.SIGNATURE_LIMIT);
    JSONObject j=parseManifest(data,signature,revision);
    if(folder.isDirectory()||folder.mkdirs()){
     Catalogue.write(new File(folder,"manifest.json.sig"),signature);
     Catalogue.write(new File(folder,"manifest.json"),data);
     prune(j);
    }
    manifest=j;revision=j.optInt("revision",0);manifestAt=System.currentTimeMillis();
    return manifest;
   }catch(Exception e){
    if(manifest!=null)return manifest;
    throw plain("Stats data could not be downloaded. Check the connection, then retry.");
   }
  }
 }

 void prune(JSONObject j)throws Exception{
  Set<String> keep=new HashSet<>(Arrays.asList("manifest.json","manifest.json.sig"));
  JSONObject titles=entries(j);
  for(Iterator<String> it=titles.keys();it.hasNext();)
   keep.add(titles.getJSONObject(it.next()).getString("sha256")+".json");
  File[] files=folder.listFiles();
  if(files!=null)for(File f:files)if(!keep.contains(f.getName()))f.delete();
 }

 // One title's bundle, from the sha-keyed cache or downloaded and verified.
 JSONObject bundle(String title,JSONObject entry)throws Exception{
  String sha=entry.getString("sha256");
  File f=new File(folder,sha+".json");
  if(f.exists()){
   try{return parseBundle(title,entry,Catalogue.read(f));}
   catch(Exception stale){f.delete();}
  }
  byte[] data;
  try{data=fetch.get(BASE+entry.getString("path"),BUNDLE_LIMIT);}
  catch(Exception e){throw plain("Stats data could not be downloaded. Check the connection, then retry.");}
  JSONObject value=parseBundle(title,entry,data);
  if(folder.isDirectory()||folder.mkdirs())Catalogue.write(f,data);
  return value;
 }

 static JSONObject parseBundle(String title,JSONObject entry,byte[] data)throws Exception{
  if(data.length!=entry.optInt("size",-1)||!Core.hash(data).equals(entry.optString("sha256")))
   throw plain("Stats data does not match the signed catalog.");
  JSONObject b;
  try{b=new JSONObject(Core.text(data));}catch(JSONException e){throw plain("Stats data could not be read.");}
  if(!title.equals(b.optString("titleId")))throw plain("Stats data is for a different title.");
  return b;
 }

 // The bundle's stats block, or null when this title has no stat support.
 static JSONObject statsBlock(JSONObject bundle){
  JSONObject stats=bundle.optJSONObject("stats");
  if(stats==null)return null;
  JSONObject definitions=stats.optJSONObject("Stats");
  if(definitions!=null&&definitions.length()>MAX_STATS)return null;
  return stats;
 }

 static String scid(JSONObject stats){
  String value=stats.optString("ServiceConfigId").trim();
  try{return value.isEmpty()?"":Core.uuid(value);}catch(Exception e){return "";}
 }

 static JSONObject definitions(JSONObject stats){
  JSONObject d=stats.optJSONObject("Stats");
  return d==null?new JSONObject():d;
 }

 static boolean hasRequests(JSONObject definition){
  if(definition==null)return false;
  for(Iterator<String> it=definition.keys();it.hasNext();)
   if(REQUEST.matcher(it.next()).matches())return true;
  return false;
 }

 // Event-based only when the catalog carries mapped requests and a template.
 // Everything else (Title, TitleBased, Event with no mapped stats) is written
 // through the title stats API after userstats discovery.
 static String mode(JSONObject stats){
  String declared=stats.optString("StatsMode");
  if(declared.equalsIgnoreCase("Title")||declared.equalsIgnoreCase("TitleBased"))return "title";
  if(stats.optString("StatTemplate").isEmpty())return "title";
  JSONObject d=definitions(stats);
  for(Iterator<String> it=d.keys();it.hasNext();)
   if(hasRequests(d.optJSONObject(it.next())))return "event";
  return "title";
 }

 JSONObject entry(String title,boolean force)throws Exception{
  Core.numeric(title);
  JSONObject titles=entries(manifest(force));
  return titles.optJSONObject(title);
 }

 // ---- current values ----------------------------------------------------

 static String displayValue(Object value){
  if(value==null||value==JSONObject.NULL)return null;
  if(value instanceof Boolean)return ((Boolean)value)?"true":"false";
  if(value instanceof Number){
   double d=((Number)value).doubleValue();
   if(Double.isFinite(d)&&d==Math.rint(d)&&Math.abs(d)<1e15)return Long.toString((long)d);
   return value.toString();
  }
  String s=value.toString();
  return s.isEmpty()?null:s;
 }

 // Match key across sources: catalog names (ARCHENEMY, AddGold.Value),
 // userstats names and TitleHub display names differ in case, spacing and
 // punctuation, so compare letters and digits only.
 static String normalizedKey(String name){
  return name==null?"":name.toLowerCase(Locale.ROOT).replaceAll("[^a-z0-9]","");
 }
 // Display name without its trailing [Field] tag, as Xbox profile
 // surfaces label the stat.
 static String displayKey(String display){
  String text=display==null?"":display;
  int open=text.lastIndexOf('[');
  if(open>=0&&text.endsWith("]"))text=text.substring(0,open);
  return normalizedKey(text);
 }
 static void putValue(Map<String,String> values,Map<String,String> types,
                      Map<String,String> originals,String name,Object value,String type){
  if(name==null||name.isEmpty()||name.length()>256||value==null||value==JSONObject.NULL
   ||value instanceof JSONObject||value instanceof JSONArray)return;
  String key=normalizedKey(name);
  // Structural keys of a stat object, never stat names themselves:
  // walking {"properties":{"value":"9.5"}} must not emit a stat
  // literally named "value".
  if(key.isEmpty()||values.containsKey(key)||key.equals("value")
   ||key.equals("displayvalue")||key.equals("currentvalue")
   ||key.equals("numbervalue")||key.equals("stringvalue")
   ||key.equals("properties")||key.equals("metadata"))return;
  String shown=displayValue(value);
  if(shown==null)return;
  values.put(key,shown);originals.put(key,name);
  if(type!=null&&!type.isEmpty())types.put(key,type);
 }
 static Object statValue(JSONObject j){
  for(String key:new String[]{"value","Value","displayValue","currentValue","numberValue","stringValue"})
   if(j.has(key)&&!j.isNull(key))return j.opt(key);
  for(String key:new String[]{"properties","Properties"}){
   JSONObject nested=j.optJSONObject(key);
   if(nested!=null)for(String inner:new String[]{"value","Value","displayValue","currentValue"})
    if(nested.has(inner)&&!nested.isNull(inner))return nested.opt(inner);
  }
  return null;
 }
 // Walks a userstats / TitleHub-stats response the way the desktop reader
 // does: any object with a name and a value is a stat. Name keys cover
 // statName/statisticName/id (TitleHub) and name/Name (userstats list and
 // batch); dictionary-shaped stats sections are read too. First match per
 // normalized name wins, so callers merge sources by priority.
 static void collect(Object node,Map<String,String> values,Map<String,String> types,Map<String,String> originals,int depth){
  collect(node,values,types,originals,depth,false);
 }
 static void collect(Object node,Map<String,String> values,Map<String,String> types,
                     Map<String,String> originals,int depth,boolean inStats){
  if(depth>12||values.size()>=MAX_STATS)return;
  if(node instanceof JSONObject){
   JSONObject j=(JSONObject)node;
   String name="";
   for(String key:new String[]{"statName","statname","statisticName","name","Name","id"}){
    name=j.optString(key);if(!name.isEmpty())break;
   }
   if(!name.isEmpty()){
    String type=j.optString("type",j.optString("valueType",
     j.optString("statisticType",j.optString("displayFormat"))));
    putValue(values,types,originals,name,statValue(j),type);
   }
   for(Iterator<String> it=j.keys();it.hasNext();){
    String key=it.next();Object child=j.opt(key);
    boolean childInStats=inStats||key.equals("stats")||key.equals("Stats");
    // Only the stats key itself opens a dictionary section. Inheriting
    // it would read nested objects such as properties.value or a
    // stat's own {"value": ...} wrapper as stat-name dictionaries.
    if((key.equals("stats")||key.equals("Stats"))&&child instanceof JSONObject){
     JSONObject entries=(JSONObject)child;
     for(Iterator<String> names=entries.keys();names.hasNext();){
      String statName=names.next();Object entry=entries.opt(statName);
      if(statName.equals("title")&&entry instanceof JSONObject){
       JSONObject inner=(JSONObject)entry;
       for(Iterator<String> innerNames=inner.keys();innerNames.hasNext();){
        String innerName=innerNames.next();Object innerEntry=inner.opt(innerName);
        putValue(values,types,originals,innerName,
         innerEntry instanceof JSONObject?statValue((JSONObject)innerEntry):innerEntry,
         innerEntry instanceof JSONObject?((JSONObject)innerEntry).optString("type"):"");
       }
      }else{
       putValue(values,types,originals,statName,
        entry instanceof JSONObject?statValue((JSONObject)entry):entry,
        entry instanceof JSONObject?((JSONObject)entry).optString("type"):"");
      }
     }
    }
    collect(child,values,types,originals,depth+1,childInStats);
   }
  }else if(node instanceof JSONArray){
   JSONArray a=(JSONArray)node;
   for(int i=0;i<a.length();i++)collect(a.opt(i),values,types,originals,depth+1,inStats);
  }
 }

 String listUrl(JSONObject account,String scid)throws Exception{
  return "https://userstats.xboxlive.com/users/xuid("+Core.numeric(account.getString("xuid"))
   +")/scids/"+Core.uuid(scid)+"/stats";
 }

 // Discovered stats for the SCID. A 404 means none are set yet, not an error.
 void discover(JSONObject account,String scid,Map<String,String> values,Map<String,String> types,Map<String,String> originals)throws Exception{
  if(scid.isEmpty())return;
  try{
   JSONObject root=xbox.call(listUrl(account,scid),account.getString("authorization"),"2","GET",null);
   collect(root,values,types,originals,0);
  }catch(Net.HttpFailure e){
   if(e.status!=404)throw httpPlain(e);
  }
 }

 // Profile-visible stats and the live service config id from TitleHub
 // decorations, as the desktop editor reads them. This is the same data
 // the Xbox profile Stats tab shows; the catalog SCID is a placeholder
 // for some titles, so the live one wins when Xbox sends it.
 String titleHubStats(JSONObject account,String title,Map<String,String> values,
                      Map<String,String> types,Map<String,String> originals)throws Exception{
  String url="https://titlehub.xboxlive.com/users/xuid("+Core.numeric(account.getString("xuid"))
   +")/titles/batch/decoration/GamePass,TitleHistory,Achievement,Stats,detail,scid,alternateTitleId,titleRecord";
  JSONObject body=new JSONObject().put("Pfns",JSONObject.NULL)
   .put("TitleIds",new JSONArray().put(title));
  JSONObject root=xbox.call(url,account.getString("authorization"),"2","POST",body);
  JSONArray titles=root.optJSONArray("titles");
  if(titles==null)return "";
  for(int i=0;i<titles.length();i++){
   JSONObject t=titles.optJSONObject(i);
   if(t==null)continue;
   if(!title.equals(t.optString("titleId"))&&!title.equals(t.optString("modernTitleId")))continue;
   Object stats=t.has("stats")?t.opt("stats"):t.opt("Stats");
   if(stats!=null&&stats!=JSONObject.NULL)
    collect(new JSONObject().put("stats",stats),values,types,originals,0);
   String scid=t.optString("serviceConfigId");
   if(scid.isEmpty()&&t.opt("scid") instanceof String)scid=t.optString("scid");
   JSONObject nested=t.optJSONObject("scid");
   if(scid.isEmpty()&&nested!=null)
    for(String key:new String[]{"scid","serviceConfigId","serviceConfigID","value","id"}){
     scid=nested.optString(key);if(!scid.isEmpty())break;
    }
   JSONObject detail=t.optJSONObject("detail");
   if(scid.isEmpty()&&detail!=null)
    for(String key:new String[]{"serviceConfigId","serviceConfigID","scid"}){
     scid=detail.optString(key);if(!scid.isEmpty())break;
    }
   try{return scid.isEmpty()?"":Core.uuid(scid);}catch(Exception e){return "";}
  }
  return "";
 }

 // Current values by title id and stat name through the userstats batch
 // endpoint, the desktop editor's read path. This bypasses the service
 // config id entirely, so it still answers when the catalog SCID is a
 // placeholder.
 void batchStats(JSONObject account,String title,Collection<String> names,
                 Map<String,String> values,Map<String,String> types,Map<String,String> originals)throws Exception{
  JSONArray wanted=new JSONArray();
  Set<String> seen=new TreeSet<>(String.CASE_INSENSITIVE_ORDER);
  for(String name:names)
   if(name!=null&&!name.isEmpty()&&name.length()<=256&&seen.add(name)&&wanted.length()<200)
    wanted.put(new JSONObject().put("Name",name).put("TitleId",Long.parseLong(title)));
  if(wanted.length()==0)return;
  JSONObject body=new JSONObject().put("ArrangeByField","xuid")
   .put("Xuids",new JSONArray().put(account.getString("xuid"))).put("Stats",wanted);
  try{
   JSONObject root=xbox.call("https://userstats.xboxlive.com/batch",
    account.getString("authorization"),"2","POST",body);
   collect(root,values,types,originals,0);
  }catch(Net.HttpFailure e){
   if(e.status!=404)throw httpPlain(e);
  }
 }

 // Current values from every read source, merged by priority: userstats
 // list under the live SCID, userstats batch, then TitleHub profile
 // stats. Returns the resolved SCID. Throws only when every source
 // failed and nothing was returned.
 String discoverAll(JSONObject account,String title,String catalogScid,Collection<String> names,
                    Map<String,String> values,Map<String,String> types,Map<String,String> originals)throws Exception{
  Map<String,String> hubValues=new LinkedHashMap<>(),hubTypes=new HashMap<>(),hubOriginals=new HashMap<>();
  String liveScid="";int attempted=0,succeeded=0;Exception failure=null;
  attempted++;
  try{liveScid=titleHubStats(account,title,hubValues,hubTypes,hubOriginals);succeeded++;}
  catch(Exception e){failure=e;}
  String scid=!liveScid.isEmpty()?liveScid:catalogScid;
  if(!scid.isEmpty()){
   attempted++;
   try{
    discover(account,scid,values,types,originals);succeeded++;
    if(values.isEmpty()&&!catalogScid.isEmpty()&&!catalogScid.equalsIgnoreCase(scid)){
     try{discover(account,catalogScid,values,types,originals);}catch(Exception ignored){}
    }
   }catch(Exception e){failure=e;}
  }
  attempted++;
  try{batchStats(account,title,names,values,types,originals);succeeded++;}
  catch(Exception e){failure=e;}
  for(Map.Entry<String,String> e:hubValues.entrySet())
   if(!values.containsKey(e.getKey())){
    values.put(e.getKey(),e.getValue());
    if(hubOriginals.containsKey(e.getKey()))originals.put(e.getKey(),hubOriginals.get(e.getKey()));
    if(hubTypes.containsKey(e.getKey()))types.put(e.getKey(),hubTypes.get(e.getKey()));
   }
  // discover/batch swallow 404 as empty success, so only throw when
  // every attempted source failed and nothing came back.
  if(values.isEmpty()&&failure!=null&&succeeded==0)throw failure;
  return scid;
 }

 // Current value for a definition: catalog name, event name and profile
 // display name, all normalized.
 static String currentFor(String name,JSONObject definition,Map<String,String> values){
  String value=values.get(normalizedKey(name));
  if(value!=null)return value;
  if(definition!=null){
   String event=eventName(definition);
   if(!event.isEmpty()){
    value=values.get(normalizedKey(event));
    if(value!=null)return value;
   }
   value=values.get(displayKey(definition.optString("DisplayName")));
   if(value!=null)return value;
  }
  return null;
 }

 static String suggested(JSONObject definition){
  if(definition==null||!definition.has("SuggestedValue")||definition.isNull("SuggestedValue"))return "";
  String value=displayValue(definition.opt("SuggestedValue"));
  return value==null?"":value;
 }

 static JSONObject row(String name,String display,String type,String current,String suggested,boolean editable)throws Exception{
  JSONObject r=new JSONObject().put("name",name)
   .put("displayName",display==null||display.isEmpty()?name:display)
   .put("type",type==null||type.isEmpty()?"Unknown":type)
   .put("suggested",suggested==null?"":suggested)
   .put("editable",editable);
  r.put("current",current==null?JSONObject.NULL:current);
  return r;
 }

 // ---- load --------------------------------------------------------------

 JSONObject titleHubLoad(JSONObject account,String title)throws Exception{
  Map<String,String> values=new LinkedHashMap<>(),types=new HashMap<>(),originals=new HashMap<>();
  String scid="";
  try{scid=titleHubStats(account,title,values,types,originals);}
  catch(Exception e){
   return new JSONObject().put("supported",false).put("title",title)
    .put("diagnostics","Stats discovery failed for Title "+title+". "+e.getMessage());}
  JSONArray rows=new JSONArray();
  List<String> keys=new ArrayList<>(values.keySet());
  Collections.sort(keys);
  for(String key:keys){
   String name=originals.containsKey(key)?originals.get(key):key;
   rows.put(row(name,"",types.get(key),values.get(key),"",false));
  }
  if(rows.length()==0)return new JSONObject().put("supported",false).put("title",title);
  return new JSONObject().put("supported",true).put("title",title)
   .put("mode","title").put("stats",rows).put("error","")
   .put("diagnostics","Stats refresh: returned "+values.size()+" values, matched "
    +rows.length()+" of "+rows.length()+" rows for Title "+title+".");
 }

 JSONObject load(JSONObject account,String title,boolean force)throws Exception{
  JSONObject entry;
  try{entry=entry(title,force);}
  catch(Exception e){return titleHubLoad(account,title);}
  if(entry==null)return titleHubLoad(account,title);
  JSONObject stats=statsBlock(bundle(title,entry));
  if(stats==null)return titleHubLoad(account,title);
  String catalogScid=scid(stats),mode=mode(stats);
  JSONObject definitions=definitions(stats);
  List<String> definitionNames=new ArrayList<>();
  for(Iterator<String> it=definitions.keys();it.hasNext();){
   String name=it.next();
   if(!mode.equals("event")||hasRequests(definitions.optJSONObject(name))){
    definitionNames.add(name);
    String event=eventName(definitions.optJSONObject(name));
    if(!event.isEmpty())definitionNames.add(event);
   }
  }
  Map<String,String> values=new LinkedHashMap<>(),types=new HashMap<>(),originals=new HashMap<>();
  String error="",scid=catalogScid;
  try{scid=discoverAll(account,title,catalogScid,definitionNames,values,types,originals);}
  catch(Exception e){error=e.getMessage();}
  JSONArray rows=new JSONArray();
  if(mode.equals("event")){
   List<String> names=new ArrayList<>();
   for(Iterator<String> it=definitions.keys();it.hasNext();){
    String name=it.next();
    if(hasRequests(definitions.optJSONObject(name)))names.add(name);
   }
   Collections.sort(names,String.CASE_INSENSITIVE_ORDER);
   Set<String> seen=new HashSet<>();
   for(String name:names){
    JSONObject d=definitions.getJSONObject(name);
    seen.add(normalizedKey(name));
    rows.put(row(name,d.optString("DisplayName"),d.optString("Type"),
     currentFor(name,d,values),suggested(d),true));
   }
   List<String> extra=new ArrayList<>(values.keySet());
   Collections.sort(extra);
   for(String key:extra){
    if(seen.contains(key))continue;
    String name=originals.containsKey(key)?originals.get(key):key;
    rows.put(row(name,"",types.get(key),values.get(key),"",false));
   }
   if(rows.length()==0)return titleHubLoad(account,title);
  }else{
   Set<String> seen=new HashSet<>();
   // Catalog definitions first, matched against every source.
   List<String> names=new ArrayList<>();
   for(Iterator<String> it=definitions.keys();it.hasNext();)names.add(it.next());
   Collections.sort(names,String.CASE_INSENSITIVE_ORDER);
   for(String name:names){
    JSONObject d=definitions.optJSONObject(name);
    String current=currentFor(name,d,values);
    seen.add(normalizedKey(name));
    if(d!=null)seen.add(displayKey(d.optString("DisplayName")));
    String type=d!=null&&!d.optString("Type").isEmpty()?d.optString("Type")
     :types.get(normalizedKey(name));
    rows.put(row(name,d==null?"":d.optString("DisplayName"),type,current,suggested(d),!scid.isEmpty()));
   }
   // Then anything else Xbox returned that the catalog does not list.
   List<String> extra=new ArrayList<>(values.keySet());
   Collections.sort(extra);
   for(String key:extra){
    if(seen.contains(key))continue;
    String name=originals.containsKey(key)?originals.get(key):key;
    rows.put(row(name,"",types.get(key),values.get(key),"",!scid.isEmpty()));
   }
   if(rows.length()==0&&error.isEmpty())
    error=scid.isEmpty()?"No writable stats were found for this game.":"No stats were found for this game yet.";
  }
  int matched=0;
  for(int i=0;i<rows.length();i++)
   if(!rows.getJSONObject(i).isNull("current"))matched++;
  String diagnostics="Stats refresh: returned "+values.size()+" values, matched "
   +matched+" of "+rows.length()+" rows for Title "+title+".";
  JSONObject out=new JSONObject().put("supported",true).put("title",title)
   .put("mode",mode).put("stats",rows).put("error",error)
   .put("diagnostics",diagnostics);
  return out;
 }

 // userstats names are matched normalized; keep the catalog spelling.
 static String originalName(String key,JSONObject definitions){
  for(Iterator<String> it=definitions.keys();it.hasNext();){
   String name=it.next();
   if(normalizedKey(name).equals(key))return name;
  }
  return key;
 }

 static String eventName(JSONObject definition){
  List<String> requests=requestKeys(definition);
  if(requests.isEmpty())return "";
  JSONObject request=definition.optJSONObject(requests.get(0));
  if(request==null)return "";
  JSONObject event=request.optJSONObject("EventName");
  return event==null?"":event.optString("Replacement");
 }

 static List<String> requestKeys(JSONObject definition){
  List<String> keys=new ArrayList<>();
  if(definition==null)return keys;
  for(Iterator<String> it=definition.keys();it.hasNext();){
   String key=it.next();
   if(REQUEST.matcher(key).matches())keys.add(key);
  }
  keys.sort(Comparator.comparingInt(k->Integer.parseInt(k.replaceAll("[^0-9]",""))));
  return keys;
 }

 // ---- typed values --------------------------------------------------------

 static Object typedValue(String input,String type,String current)throws Exception{
  String value=input==null?"":input.trim();
  if(value.isEmpty())throw plain("Enter a new value.");
  if(value.length()>512)throw plain("That value is too long.");
  String hint=(type==null?"":type).toLowerCase(Locale.ROOT);
  if(hint.contains("string"))return value;
  if(hint.contains("bool")){
   if(value.equalsIgnoreCase("true"))return Boolean.TRUE;
   if(value.equalsIgnoreCase("false"))return Boolean.FALSE;
   throw plain("Enter true or false.");
  }
  if(hint.contains("int")||hint.contains("long")||hint.contains("uint")){
   if(!value.matches("[+-]?[0-9]+"))throw plain("Enter a whole number.");
   try{return Long.parseLong(value);}catch(NumberFormatException e){throw plain("That number is too large.");}
  }
  if(hint.contains("double")||hint.contains("float")||hint.contains("single")
   ||hint.contains("decimal")||hint.contains("number")){
   if(!value.matches("[+-]?([0-9]+(\\.[0-9]*)?|\\.[0-9]+)([eE][+-]?[0-9]+)?"))
    throw plain("Enter a number with a decimal point if needed.");
   double d=Double.parseDouble(value);
   if(!Double.isFinite(d))throw plain("That number is too large.");
   return d;
  }
  // Unknown or None: infer from the input, like the desktop editor.
  if(value.equalsIgnoreCase("true"))return Boolean.TRUE;
  if(value.equalsIgnoreCase("false"))return Boolean.FALSE;
  if(value.matches("[+-]?[0-9]+")){
   try{return Long.parseLong(value);}catch(NumberFormatException ignored){}
  }
  if(value.matches("[+-]?([0-9]+\\.[0-9]*|\\.[0-9]+)([eE][+-]?[0-9]+)?")){
   double d=Double.parseDouble(value);
   if(Double.isFinite(d))return d;
  }
  return value;
 }

 static String literal(Object typed){
  if(typed instanceof String)return JSONObject.quote((String)typed);
  return typed.toString();
 }

 static boolean valueMatches(String observed,Object typed){
  if(observed==null)return false;
  if(typed instanceof String)return observed.equals(typed);
  try{
   Object parsed=typedValue(observed,typed instanceof Boolean?"Boolean"
    :typed instanceof Double?"Double":"Integer",null);
   if(typed instanceof Number&&parsed instanceof Number)
    return ((Number)typed).doubleValue()==((Number)parsed).doubleValue();
   return typed.equals(parsed);
  }catch(Exception e){return false;}
 }


 // ---- submitted values (pending verification) -----------------------------
 //
 // Store shape, persisted by SessionEngine in the vault disk:
 // {xuid:{titleId:{statNameLower:{name,value,submittedAt,
 //                                 lastValue,lastStatus,lastAt}}}}
 // value/submittedAt is the last submitted value Xbox has not shown yet;
 // last* is the latest write outcome for diagnostics and is kept after the
 // pending value clears. A failed attempt updates last* only, so an earlier
 // submitted value stays pending.

 static JSONObject statEntry(JSONObject store,String xuid,String title,String name,boolean create)throws Exception{
  if(store==null||xuid==null||xuid.isEmpty()||title==null||name==null||name.isEmpty())return null;
  JSONObject account=store.optJSONObject(xuid);
  if(account==null){if(!create)return null;account=new JSONObject();store.put(xuid,account);}
  JSONObject byTitle=account.optJSONObject(title);
  if(byTitle==null){if(!create)return null;byTitle=new JSONObject();account.put(title,byTitle);}
  String key=normalizedKey(name);
  JSONObject entry=byTitle.optJSONObject(key);
  if(entry==null&&create){entry=new JSONObject().put("name",name);byTitle.put(key,entry);}
  return entry;
 }

 static void recordSubmitted(JSONObject store,String xuid,String title,String name,String value,String status,long at)throws Exception{
  JSONObject entry=statEntry(store,xuid,title,name,true);
  if(entry==null)return;
  String shown=value==null?"":value.trim();
  if("Verified".equals(status)){entry.remove("value");entry.remove("submittedAt");}
  else entry.put("value",shown).put("submittedAt",at);
  entry.put("name",name).put("lastValue",shown)
   .put("lastStatus",status==null?"Submitted, refresh to verify":status).put("lastAt",at);
 }

 static void recordFailed(JSONObject store,String xuid,String title,String name,String value,String status,long at)throws Exception{
  JSONObject entry=statEntry(store,xuid,title,name,true);
  if(entry==null)return;
  entry.put("name",name).put("lastValue",value==null?"":value.trim())
   .put("lastStatus",status==null?"Failed":status).put("lastAt",at);
 }

 // Xbox may render the submitted value in another numeric/boolean spelling
 // (42 vs 42.0, True vs true); those count as the same value appearing.
 static boolean valuesEqual(String a,String b){
  if(a==null||b==null)return false;
  String x=a.trim(),y=b.trim();
  if(x.equals(y))return true;
  if((x.equalsIgnoreCase("true")||x.equalsIgnoreCase("false"))
   &&(y.equalsIgnoreCase("true")||y.equalsIgnoreCase("false")))
   return x.equalsIgnoreCase(y);
  String number="[+-]?([0-9]+(\\.[0-9]*)?|\\.[0-9]+)([eE][+-]?[0-9]+)?";
  if(x.matches(number)&&y.matches(number)){
   try{return new java.math.BigDecimal(x).compareTo(new java.math.BigDecimal(y))==0;}
   catch(NumberFormatException ignored){return false;}
  }
  return false;
 }

 // Merges pending submitted values into loaded rows. A row whose Xbox value
 // now matches the submitted value clears the pending entry (returns true
 // when the store changed and should be saved); otherwise the row carries
 // submitted/submittedAt so the UI can show it next to the Xbox value.
 static boolean applyPending(JSONObject store,String xuid,String title,JSONObject loaded)throws Exception{
  if(store==null||loaded==null)return false;
  JSONArray rows=loaded.optJSONArray("stats");
  if(rows==null)return false;
  boolean changed=false;
  for(int i=0;i<rows.length();i++){
   JSONObject row=rows.optJSONObject(i);
   if(row==null)continue;
   JSONObject entry=statEntry(store,xuid,title,row.optString("name"),false);
   if(entry==null||!entry.has("value"))continue;
   String submitted=entry.optString("value");
   String current=row.isNull("current")?null:row.optString("current");
   if(current!=null&&!current.isEmpty()&&valuesEqual(current,submitted)){
    entry.remove("value");entry.remove("submittedAt");
    entry.put("lastStatus","Verified");
    changed=true;
   }else{
    row.put("submitted",submitted).put("submittedAt",entry.optLong("submittedAt",0));
   }
  }
  return changed;
 }

 static String cleanLine(String value){
  String s=value==null?"":value.replaceAll("[\\p{Cntrl}]+"," ").trim();
  return s.length()>120?s.substring(0,120):s;
 }

 // Latest write outcomes for one account, newest first. Stat, value, status
 // and time only: no tokens or other account data.
 static String diagnosticsLines(JSONObject store,String xuid)throws Exception{
  JSONObject account=store==null||xuid==null?null:store.optJSONObject(xuid);
  if(account==null)return "";
  List<String[]> lines=new ArrayList<>();
  for(Iterator<String> titles=account.keys();titles.hasNext();){
   String title=titles.next();JSONObject byTitle=account.optJSONObject(title);
   if(byTitle==null)continue;
   for(Iterator<String> names=byTitle.keys();names.hasNext();){
    JSONObject entry=byTitle.optJSONObject(names.next());
    if(entry==null||entry.optString("lastStatus").isEmpty())continue;
    long at=entry.optLong("lastAt",0);
    String when=at>0?Instant.ofEpochMilli(at).toString():"time unknown";
    lines.add(new String[]{String.valueOf(at),
     "- Title "+cleanLine(title)+" · "+cleanLine(entry.optString("name"))
     +" = "+cleanLine(entry.optString("lastValue"))
     +" · "+cleanLine(entry.optString("lastStatus"))+" · "+when+"\n"});
   }
  }
  if(lines.isEmpty())return "";
  lines.sort((a,b)->Long.compare(Long.parseLong(b[0]),Long.parseLong(a[0])));
  StringBuilder out=new StringBuilder("Stat writes:\n");
  for(int i=0;i<Math.min(10,lines.size());i++)out.append(lines.get(i)[1]);
  return out.toString();
 }

 // ---- event-based payloads ------------------------------------------------

 List<String> eventPayloads(JSONObject account,String title,String name,String input)throws Exception{
  JSONObject entry=entry(title,false);
  if(entry==null)throw plain("Stats are not supported for this game.");
  JSONObject stats=statsBlock(bundle(title,entry));
  if(stats==null||!mode(stats).equals("event"))throw plain("Stats are not supported for this game.");
  JSONObject definition=definitions(stats).optJSONObject(name);
  if(definition==null||!hasRequests(definition))throw plain("That stat cannot be edited. Reload stats, then retry.");
  Object typed=typedValue(input,definition.optString("Type"),null);
  String template=stats.optString("StatTemplate")
   .replace("\"REPLACEVALUE\"",literal(typed))
   .replace("REPLACEVALUE",typed instanceof String?(String)typed:literal(typed));
  JSONArray requests=new JSONArray();
  for(String key:requestKeys(definition)){
   JSONObject request=definition.optJSONObject(key);
   if(request==null)throw plain("Stat data is incomplete for this game.");
   JSONArray ops=new JSONArray();
   for(Iterator<String> it=request.keys();it.hasNext();){
    JSONObject replacement=request.optJSONObject(it.next());
    if(replacement==null)continue;
    if(!replacement.optString("ReplacementType","Replace").equalsIgnoreCase("Replace"))
     throw plain("Stat data is incomplete for this game.");
    String target=replacement.optString("Target");
    Object raw=replacement.opt("Replacement");
    if(target.isEmpty()||raw==null||raw==JSONObject.NULL)throw plain("Stat data is incomplete for this game.");
    String value=raw instanceof String?(String)raw:raw.toString();
    value=value.replace("\"REPLACEVALUE\"",literal(typed))
     .replace("REPLACEVALUE",typed instanceof String?(String)typed:literal(typed));
    ops.put(new JSONObject().put("target",target).put("value",value));
   }
   if(ops.length()==0)throw plain("Stat data is incomplete for this game.");
   requests.put(ops);
  }
  List<String> built;
  try{
   built=Core.payloads(template,requests,title,account.getString("xuid"),System.currentTimeMillis());
  }catch(Exception e){
   throw plain("Stat data is incomplete for this game.");
  }
  List<String> out=new ArrayList<>();
  for(String payload:built){
   boolean substituted=payload.contains("\"STATPAYLOADINPUT\"");
   payload=payload.replace("\"STATPAYLOADINPUT\"",literal(typed));
   if(payload.contains("STATPAYLOADINPUT"))
    payload=payload.replace("STATPAYLOADINPUT",typed instanceof String?(String)typed:literal(typed));
   if(!substituted&&!definition.optString("PayloadField").isEmpty()
    &&!payload.contains(literal(typed)))
    throw plain("Stat data is incomplete for this game.");
   JSONObject parsed;
   try{parsed=new JSONObject(payload);}catch(JSONException e){throw plain("Stat data is incomplete for this game.");}
   // Hypothesis test (2026-12-16): stat templates carry only
   // {"policies":0} metadata, while working achievement payloads carry
   // the ext.metadata field schema
   // {"f":{"baseData":{"f":{"properties":{"f":{field:4}}}}}}. Add the
   // schema for the fields actually present, matching properties vs
   // measurements placement. Event name stays the bare template name,
   // isolating this from the failed qualified-name test. Revert by
   // removing this block and metadataFieldSchema.
   JSONObject base=parsed.optJSONObject("data")==null?null
    :parsed.optJSONObject("data").optJSONObject("baseData");
   if(base!=null){
    JSONObject ext=parsed.optJSONObject("ext");
    if(ext==null){ext=new JSONObject();parsed.put("ext",ext);}
    JSONObject metadata=ext.optJSONObject("metadata");
    if(metadata==null){metadata=new JSONObject().put("policies",0);ext.put("metadata",metadata);}
    if(!metadata.has("f")){
     JSONObject schema=metadataFieldSchema(base,typed);
     if(schema!=null)metadata.put("f",schema);
    }
   }
   out.add(parsed.toString());
  }
  return out;
 }

 // ext.metadata "f" field schema for the properties/measurements fields
 // present in baseData, in the shape working achievement payloads carry:
 // {"baseData":{"f":{"measurements":{"f":{"Value":4}}}}}. Field codes
 // match catalog examples: 4, or 6 for a double measurement. Null when
 // the payload carries no fields.
 static JSONObject metadataFieldSchema(JSONObject base,Object typed)throws JSONException{
  JSONObject sections=new JSONObject();
  for(String section:new String[]{"properties","measurements"}){
   JSONObject fields=base.optJSONObject(section);
   if(fields==null||fields.length()==0)continue;
   JSONObject codes=new JSONObject();
   for(Iterator<String> it=fields.keys();it.hasNext();){
    String field=it.next();
    codes.put(field,section.equals("measurements")&&typed instanceof Double?6:4);
   }
   sections.put(section,new JSONObject().put("f",codes));
  }
  if(sections.length()==0)return null;
  return new JSONObject().put("baseData",new JSONObject().put("f",sections));
 }

 boolean isEvent(String title)throws Exception{
  JSONObject entry=entry(title,false);
  if(entry==null)return false;
  JSONObject stats=statsBlock(bundle(title,entry));
  return stats!=null&&mode(stats).equals("event");
 }

 // ---- title-based write ---------------------------------------------------

 static long extractRevision(Object node,int depth){
  if(depth>12)return 0;
  if(node instanceof JSONObject){
   JSONObject j=(JSONObject)node;
   for(String key:new String[]{"previousRevision","PreviousRevision","revision","Revision"}){
    Object v=j.opt(key);
    if(v instanceof Number)return ((Number)v).longValue();
    if(v instanceof String){
     try{return Long.parseLong(((String)v).trim());}catch(NumberFormatException ignored){}
    }
   }
   for(Iterator<String> it=j.keys();it.hasNext();){
    long found=extractRevision(j.opt(it.next()),depth+1);
    if(found!=0)return found;
   }
  }else if(node instanceof JSONArray){
   JSONArray a=(JSONArray)node;
   for(int i=0;i<a.length();i++){
    long found=extractRevision(a.opt(i),depth+1);
    if(found!=0)return found;
   }
  }
  return 0;
 }

 String singleUrl(JSONObject account,String scid,String name)throws Exception{
  return listUrl(account,scid)+"/"+Net.enc(name)+"?include=value,metadata";
 }

 // Current value and revision for one stat; a 404 means it is not set yet.
 JSONObject readSingle(JSONObject account,String scid,String name)throws Exception{
  try{
   JSONObject root=xbox.call(singleUrl(account,scid,name),account.getString("authorization"),"2","GET",null);
   Map<String,String> values=new LinkedHashMap<>(),types=new HashMap<>(),originals=new HashMap<>();
   collect(root,values,types,originals,0);
   String current=values.get(normalizedKey(name));
   if(current==null&&values.size()==1)current=values.values().iterator().next();
   JSONObject out=new JSONObject().put("revision",extractRevision(root,0));
   out.put("current",current==null?JSONObject.NULL:current);
   return out;
  }catch(Net.HttpFailure e){
   if(e.status==404)return new JSONObject().put("revision",0).put("current",JSONObject.NULL);
   throw httpPlain(e);
  }
 }

 JSONObject writeTitle(JSONObject account,String title,String name,String input)throws Exception{
  JSONObject entry=entry(title,false);
  if(entry==null)throw plain("Stats are not supported for this game.");
  JSONObject stats=statsBlock(bundle(title,entry));
  if(stats==null||!mode(stats).equals("title"))throw plain("Stats are not supported for this game.");
  String scid=scid(stats);
  // Catalog SCID can be a placeholder; prefer the live TitleHub one.
  try{
   Map<String,String> v=new LinkedHashMap<>(),t=new HashMap<>(),o=new HashMap<>();
   String live=titleHubStats(account,title,v,t,o);
   if(!live.isEmpty())scid=live;
  }catch(Exception ignored){}
  if(scid.isEmpty())throw plain("No writable stats were found for this game.");
  if(name==null||name.isEmpty()||name.length()>256)throw plain("That stat cannot be edited. Reload stats, then retry.");
  JSONObject definitions=definitions(stats);
  JSONObject definition=definitions.optJSONObject(name);
  Map<String,String> values=new LinkedHashMap<>(),types=new HashMap<>(),originals=new HashMap<>();
  discover(account,scid,values,types,originals);
  String key=normalizedKey(name);
  if(definition==null&&!values.containsKey(key))
   throw plain("That stat cannot be edited. Reload stats, then retry.");
  String type=definition!=null&&!definition.optString("Type").isEmpty()
   ?definition.optString("Type"):types.get(key);
  Object typed=typedValue(input,type,values.get(key));
  JSONObject before=readSingle(account,scid,name);
  long previous=before.optLong("revision",0);
  long revision=Math.max(System.currentTimeMillis()/1000,previous+1);
  String writeValue=typed instanceof String?(String)typed:typed.toString();
  JSONObject body=new JSONObject()
   .put("$schema","http://stats.xboxlive.com/2017-1/schema#")
   .put("previousRevision",previous)
   .put("revision",revision)
   .put("timestamp",Instant.now().toString())
   .put("stats",new JSONObject().put("title",
    new JSONObject().put(name,new JSONObject().put("value",writeValue))));
  String url="https://statswrite.xboxlive.com/stats/users/"+Core.numeric(account.getString("xuid"))
   +"/scids/"+Core.uuid(scid);
  try{
   xbox.call(url,account.getString("authorization"),"4","PATCH",body);
  }catch(Net.HttpFailure e){
   if(e.status==400||e.status==404||e.status==405||e.status==422)
    throw plain("This stat cannot be written.");
   throw httpPlain(e);
  }
  String status="Submitted, refresh to verify";
  // current is only what Xbox showed on readback; the submitted value is
  // reported separately so it is never mistaken for a confirmed value.
  String current=null;
  try{
   JSONObject after=readSingle(account,scid,name);
   if(!after.isNull("current")){
    current=after.optString("current");
    if(valueMatches(current,typed))status="Verified";
   }
  }catch(Exception ignored){
   // The write was accepted; a failed readback only delays verification.
  }
  JSONObject result=new JSONObject().put("name",name).put("status",status)
   .put("submitted",displayValue(typed));
  result.put("current",current==null?JSONObject.NULL:current);
  return result;
 }
}
