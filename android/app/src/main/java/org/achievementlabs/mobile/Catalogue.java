package org.achievementlabs.mobile;
import android.content.Context;
import org.json.*;
import java.io.*;
import java.nio.file.*;
import java.util.*;
// Event data comes only from the signed catalog (CatalogFeed): the verified index is kept in files/catalog/ and each
// title's recipes are downloaded when it is first opened. Imported offline packs (synced) fill titles the index lacks.
// The bundled assets hold only achievement packs, hubs and totals.
final class Catalogue {
 interface Fetch { byte[] get(String url,int limit)throws Exception; }
 final Context context;final File folder;final JSONArray packs;final Fetch fetch;final Object lock=new Object();
 JSONObject index=new JSONObject(),synced=new JSONObject();int revision=0;String cachedTitle;JSONObject cachedValue;
 Catalogue(File folder,Fetch fetch){context=null;this.folder=folder;this.fetch=fetch;packs=new JSONArray();}
 Catalogue(Context c)throws Exception{context=c;folder=new File(c.getFilesDir(),"catalog");fetch=(url,limit)->Net.raw(url,"GET",null,null,null,null,limit);packs=new JSONObject(asset("achievement-packs.json")).getJSONArray("titles");JSONArray hubs=new JSONObject(asset("achievement-hubs.json")).getJSONArray("titles");for(int i=0;i<hubs.length();i++)packs.put(hubs.getJSONObject(i));try{load();}catch(Exception e){index=new JSONObject();revision=0;}}
 String asset(String path)throws Exception{try(InputStream in=context.getAssets().open("catalogue/"+path);ByteArrayOutputStream b=new ByteArrayOutputStream()){byte[] buf=new byte[8192];int n;while((n=in.read(buf))!=-1)b.write(buf,0,n);return Core.text(b.toByteArray());}}
 static byte[] read(File f)throws Exception{return Files.readAllBytes(f.toPath());}
 static void write(File f,byte[] data)throws Exception{File tmp=new File(f.getPath()+".tmp");Files.write(tmp.toPath(),data);Files.move(tmp.toPath(),f.toPath(),StandardCopyOption.REPLACE_EXISTING,StandardCopyOption.ATOMIC_MOVE);}
 // The cached index is verified again on every start, so a modified file is never trusted.
 void load()throws Exception{File i=new File(folder,"index.json"),s=new File(folder,"index.json.sig");if(!i.exists()||!s.exists())return;JSONObject j=CatalogFeed.index(read(i),read(s),0);synchronized(lock){index=j.getJSONObject("titles");revision=j.getInt("revision");cachedTitle=null;cachedValue=null;}}
 boolean empty(){synchronized(lock){return index.length()==0;}}
 // Upstream Under Construction label (catalog PR #23): warning instead of plain Partially Supported.
 boolean underConstruction(String title){synchronized(lock){JSONObject e=index.optJSONObject(title);return e!=null&&e.optBoolean("underConstruction");}}
 JSONArray underConstructionTitles(){JSONArray out=new JSONArray();synchronized(lock){for(java.util.Iterator<String> it=index.keys();it.hasNext();){String id=it.next();if(index.optJSONObject(id)!=null&&index.optJSONObject(id).optBoolean("underConstruction"))out.put(id);}}return out;}
 boolean hasEventData(String title){synchronized(lock){JSONObject e=index.optJSONObject(title);return (e!=null&&e.isNull("reason"))||synced.has(title);}}
 boolean hasKnownAchievements(String title){for(int i=0;i<packs.length();i++)if(title.equals(packs.optJSONObject(i).optString("titleId")))return true;return false;}
 int ready(){int n=0;synchronized(lock){for(Iterator<String> it=index.keys();it.hasNext();)if(index.optJSONObject(it.next()).isNull("reason"))n++;}return n;}
 // Downloads and installs a newer signed index; returns the number of titles with mobile recipes.
 int sync()throws Exception{byte[] data=fetch.get(CatalogFeed.INDEX,CatalogFeed.INDEX_LIMIT),signature=fetch.get(CatalogFeed.SIGNATURE,CatalogFeed.SIGNATURE_LIMIT);return install(data,signature);}
 int install(byte[] data,byte[] signature)throws Exception{
  JSONObject j;synchronized(lock){j=CatalogFeed.index(data,signature,revision);}
  if(!folder.isDirectory()&&!folder.mkdirs())throw new Exception("Event catalog storage is unavailable.");
  write(new File(folder,"index.json.sig"),signature);write(new File(folder,"index.json"),data);
  JSONObject titles=j.getJSONObject("titles");Set<String> keep=new HashSet<>(Arrays.asList("index.json","index.json.sig"));
  for(Iterator<String> it=titles.keys();it.hasNext();){JSONObject e=titles.getJSONObject(it.next());if(e.isNull("reason"))keep.add(file(e));}
  File[] files=folder.listFiles();if(files!=null)for(File f:files)if(!keep.contains(f.getName()))f.delete();
  synchronized(lock){index=titles;revision=j.getInt("revision");cachedTitle=null;cachedValue=null;}return ready();
 }
 static String file(JSONObject entry)throws Exception{return entry.getString("path").substring("titles/".length());}
 // Template and recipes for a title: signed catalog first, then an imported pack. Throws the reason shown to the user.
 JSONObject title(String title)throws Exception{
  Core.numeric(title);JSONObject entry;synchronized(lock){if(title.equals(cachedTitle))return cachedValue;entry=index.optJSONObject(title);}
  JSONObject value=null;
  if(entry!=null&&entry.isNull("reason")){File f=new File(folder,file(entry));
   if(f.exists()){try{value=CatalogFeed.title(title,entry,read(f),System.currentTimeMillis());}catch(Exception stale){f.delete();}}
   if(value==null){byte[] data=fetch.get(CatalogFeed.BASE+entry.getString("path"),CatalogFeed.TITLE_LIMIT);value=CatalogFeed.title(title,entry,data,System.currentTimeMillis());if(folder.isDirectory()||folder.mkdirs())write(f,data);}}
  else if(entry!=null)throw new Exception(entry.getString("reason"));
  else if(synced.has(title))value=synced.getJSONObject(title);
  else throw new Exception(empty()?"Event data has not been downloaded yet. Connect to the internet, then sync events in Settings.":"No mobile event data is available for this title.");
  synchronized(lock){cachedTitle=title;cachedValue=value;}return value;
 }
 // "" when the title has mobile recipes, otherwise the reason shown on its achievements.
 String unavailable(String title){try{title(title);return "";}catch(Exception e){return e.getMessage()==null?"Event data could not be loaded.":e.getMessage();}}
 boolean matches(JSONObject game,JSONObject definition){JSONArray platforms=definition.optJSONArray("platforms"),devices=game.optJSONArray("devices");if(platforms==null||platforms.length()==0)return true;if(devices==null)return false;for(int i=0;i<platforms.length();i++)for(int x=0;x<devices.length();x++)if(platforms.optString(i).equals(devices.optString(x)))return true;return false;}
 boolean mapped(String title,String id){try{return recipes(title).has(id);}catch(Exception e){return false;}}
 JSONObject recipes(String title)throws Exception{return title(title).getJSONObject("recipes").getJSONObject("recipes");}
 List<String> payloads(String title,String id,String xuid)throws Exception{JSONObject value=title(title),recipes=value.getJSONObject("recipes");JSONObject loops=recipes.optJSONObject("loops");return Core.payloads(value.getString("template"),recipes.getJSONObject("recipes").getJSONArray(id),loops==null?1:loops.optInt(id,1),title,xuid,System.currentTimeMillis());}
 String pack(JSONObject game,JSONObject row)throws Exception{String title=game.getString("titleId"),id=row.getString("id"),name=row.optString("name");for(int i=0;i<packs.length();i++){JSONObject t=packs.getJSONObject(i);if(!title.equals(t.getString("titleId")))continue;JSONArray devices=game.optJSONArray("devices"),platform=t.optJSONArray("platforms");boolean match=platform==null||platform.length()==0;if(devices!=null&&platform!=null)for(int d=0;d<devices.length();d++)if(platform.toString().contains("\""+devices.getString(d)+"\""))match=true;if(!match)continue;JSONArray groups=t.getJSONArray("packs");for(int g=0;g<groups.length();g++){JSONObject p=groups.getJSONObject(g);JSONArray a=p.getJSONArray("achievements");for(int x=0;x<a.length();x++){JSONObject e=a.getJSONObject(x);if(id.equals(e.getString("id"))&&name.equalsIgnoreCase(e.getString("name")))return p.getString("name");}}}return "Unclassified achievements";}
 // Offline pack import: adds titles the signed catalog does not provide. Titles it provides are never replaced.
 int merge(JSONObject feed)throws Exception{if(feed.getInt("schemaVersion")!=1||!feed.getString("archiveSHA256").matches("[a-f0-9]{64}")||java.time.Instant.parse(feed.getString("generatedAt")).isAfter(java.time.Instant.now().plusSeconds(86400)))throw new Exception("Invalid public feed.");JSONObject titles=feed.getJSONObject("titles"),next=new JSONObject(synced.toString());if(titles.length()>5000)throw new Exception("Feed limit exceeded.");int count=0,checks=0;for(Iterator<String> it=titles.keys();it.hasNext();){String id=it.next();JSONObject entry;synchronized(lock){entry=index.optJSONObject(id);}if((entry!=null&&entry.isNull("reason"))||next.has(id))continue;Core.numeric(id);JSONObject t=titles.getJSONObject(id),recipes=t.getJSONObject("recipes").getJSONObject("recipes");String template=t.getString("template");if(template.length()>1024*1024||recipes.length()>10000)throw new Exception("Feed limit exceeded.");for(Iterator<String> ids=recipes.keys();ids.hasNext();){if(++checks>50000)throw new Exception("Feed limit exceeded.");String a=Core.numeric(ids.next());JSONObject loops=t.getJSONObject("recipes").optJSONObject("loops");Core.payloads(template,recipes.getJSONArray(a),loops==null?1:loops.optInt(a,1),id,"0",System.currentTimeMillis());}if(recipes.length()>0){next.put(id,t);count++;}}synced=next;synchronized(lock){cachedTitle=null;cachedValue=null;}return count;}
}
