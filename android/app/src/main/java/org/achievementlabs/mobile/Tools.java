package org.achievementlabs.mobile;
import org.json.*;
import java.util.*;
// Xbox tools ported from the iOS app (IdentityLookup, StoreConverter, SocialCleanup,
// TitleListExtractor, LFGService, Xbox360Gamerpic). All requests go through Net, so the
// same host allowlist and authorization handling apply. No tokens are returned to JS.
final class Tools {
 static String auth(JSONObject account){return account.optString("authorization");}
 static JSONArray profiles(JSONObject root)throws Exception{
  JSONArray users=root.optJSONArray("profileUsers");
  if(users==null)throw new Exception("Xbox did not return profile data.");
  JSONArray out=new JSONArray();
  for(int i=0;i<users.length();i++){JSONObject p=users.getJSONObject(i);String tag="";
   JSONArray settings=p.optJSONArray("settings");
   if(settings!=null)for(int x=0;x<settings.length();x++)if("Gamertag".equals(settings.getJSONObject(x).optString("id")))tag=settings.getJSONObject(x).optString("value");
   out.put(new JSONObject().put("xuid",Core.numeric(p.getString("id"))).put("gamertag",tag));}
  return out;
 }
 static JSONObject identityLookup(JSONObject account,String query)throws Exception{
  String value=query.trim();
  if(value.isEmpty()||value.length()>64)throw new Exception("Enter a gamertag or numeric XUID.");
  boolean numeric=value.matches("[0-9]+");
  String url=numeric?"https://profile.xboxlive.com/users/xuid("+value+")/profile/settings?settings=Gamertag"
   :"https://profile.xboxlive.com/users/gt("+Net.enc(value)+")/profile/settings?settings=Gamertag";
  JSONArray found=profiles(Net.xbox(url,auth(account),"2","GET",null));
  if(found.length()==0)throw new Exception(numeric?"XUID not found.":"Gamertag not found.");
  return new JSONObject().put("results",found);
 }
 static JSONArray storeMatches(JSONObject root)throws Exception{
  JSONArray out=new JSONArray(),products=root.optJSONArray("Products");
  if(products==null)return out;
  for(int i=0;i<products.length();i++){JSONObject p=products.getJSONObject(i);
   String product=p.optString("ProductId");if(product.isEmpty())continue;
   JSONArray alternates=p.optJSONArray("AlternateIds");String title="";
   if(alternates!=null)for(int x=0;x<alternates.length();x++){JSONObject a=alternates.getJSONObject(x);
    if("XboxTitleId".equals(a.optString("IdType")))title=a.optString("Value");}
   if(title.isEmpty())continue;
   String name="";JSONArray localized=p.optJSONArray("LocalizedProperties");
   if(localized!=null&&localized.length()>0)name=localized.getJSONObject(0).optString("ProductTitle");
   out.put(new JSONObject().put("productId",product).put("titleId",title).put("name",name));}
  return out;
 }
 static JSONObject storeConvert(String query,boolean byProduct)throws Exception{
  String value=query.trim(),url;
  if(byProduct){if(!value.matches("[A-Za-z0-9]{6,32}"))throw new Exception("Enter a Store product ID (letters and digits, e.g. 9NBLGGH4V0PH).");
   url="https://displaycatalog.mp.microsoft.com/v7.0/products?bigIds="+value+"&market=US&languages=en-US,neutral";}
  else{Core.numeric(value);
   url="https://displaycatalog.mp.microsoft.com/v7.0/products/lookup?alternateId=XboxTitleId&value="+value+"&market=US&languages=en-US,neutral";}
  JSONArray found=storeMatches(new JSONObject(Net.read(url,"GET",null,null,null,null,8*1024*1024)));
  if(found.length()==0)throw new Exception(byProduct?"No Xbox Title ID is published for that product ID.":"No Store product is published for that Title ID.");
  return new JSONObject().put("results",found);
 }
 static final int SOCIAL_PAGE=100;
 static boolean socialListOk(String list){return list.equals("friends")||list.equals("following")||list.equals("followers");}
 static JSONObject socialRawPage(JSONObject account,String list,int skip)throws Exception{
  String base=list.equals("followers")?"https://peoplehub.xboxlive.com/users/me/people/followers"
   :"https://peoplehub.xboxlive.com/users/me/people/social";
  return Net.xbox(base+"?maxItems="+SOCIAL_PAGE+"&startIndex="+Math.max(0,skip)+"&skipItems="+Math.max(0,skip),auth(account),"2","GET",null);}
 static long socialTotal(JSONObject root){
  for(String key:new String[]{"totalPeople","totalCount","totalPeopleCount","peopleCount","totalItems","count"}){
   Object v=root.opt(key);
   if(v instanceof Number)return ((Number)v).longValue();
   if(v instanceof String){try{return Long.parseLong((String)v);}catch(Exception ignored){}}}
  JSONObject summary=root.optJSONObject("recommendationSummary");
  return summary==null?-1:socialTotal(summary);}
 static JSONObject socialPerson(JSONObject p,String list){
  String xuid=p.optString("xuid");if(!xuid.matches("[0-9]+"))return null;
  boolean following=p.optBoolean("isFollowingCaller"),followed=p.optBoolean("isFollowedByCaller");
  if(list.equals("friends")&&!(following&&followed))return null;
  if(list.equals("following")&&!(following&&!followed))return null;
  String tag=p.optString("gamertag");
  if(tag.isEmpty())tag=p.optString("modernGamertag");
  if(tag.isEmpty())tag=p.optString("uniqueModernGamertag");
  if(tag.isEmpty())tag=p.optString("displayName");
  String pic=p.optString("displayPicRaw");
  if(pic.isEmpty())pic=p.optString("gamerpic");
  if(pic.isEmpty())pic=p.optString("displayPicUrlRaw");
  try{return new JSONObject().put("xuid",xuid).put("gamertag",tag).put("gamerpic",pic);}
  catch(Exception e){return null;}}
 static JSONObject socialPage(JSONObject account,String list,int skip)throws Exception{
  if(!socialListOk(list))throw new Exception("Unknown list.");
  JSONObject root=socialRawPage(account,list,skip);
  JSONArray raw=root.optJSONArray("people");
  int rawCount=raw==null?0:raw.length();
  JSONArray people=new JSONArray();
  if(raw!=null)for(int i=0;i<raw.length();i++){JSONObject person=socialPerson(raw.getJSONObject(i),list);if(person!=null)people.put(person);}
  long total=socialTotal(root);
  int nextSkip=skip+rawCount;
  boolean hasMore=rawCount>0&&(total>=0?nextSkip<total:rawCount>=SOCIAL_PAGE);
  JSONObject out=new JSONObject().put("list",list).put("people",people)
   .put("nextSkip",nextSkip).put("hasMore",hasMore);
  if(total>=0)out.put("total",total);
  return out;}
 static JSONObject socialCount(JSONObject account,String list)throws Exception{
  if(!socialListOk(list))throw new Exception("Unknown list.");
  JSONObject first=socialPage(account,list,0);
  if(list.equals("followers")&&first.has("total"))
   return new JSONObject().put("list",list).put("count",first.getLong("total"));
  Set<String> seen=new HashSet<>();
  JSONArray people=first.getJSONArray("people");
  for(int i=0;i<people.length();i++)seen.add(people.getJSONObject(i).getString("xuid"));
  JSONObject current=first;int pages=1;
  while(current.optBoolean("hasMore")&&pages<200){
   current=socialPage(account,list,current.getInt("nextSkip"));
   JSONArray rows=current.getJSONArray("people");
   for(int i=0;i<rows.length();i++)seen.add(rows.getJSONObject(i).getString("xuid"));
   pages++;
   if(list.equals("followers")&&!current.has("total")&&pages>=2)break;}
  if(list.equals("followers")&&current.has("total"))
   return new JSONObject().put("list",list).put("count",current.getLong("total"));
  return new JSONObject().put("list",list).put("count",seen.size());}
 static void socialRemoveChunk(JSONObject account,List<String> xuids)throws Exception{
  JSONArray chunk=new JSONArray();for(String xuid:xuids)chunk.put(xuid);
  Net.xbox("https://social.xboxlive.com/bulk/users/me/people/friends/v2?method=remove",auth(account),"2","POST",new JSONObject().put("xuids",chunk));}
 static JSONObject socialRemoveOne(JSONObject account,String list,String xuid)throws Exception{
  if(!socialListOk(list))throw new Exception("Unknown list.");
  socialRemoveChunk(account,Collections.singletonList(Core.numeric(xuid.trim())));
  return new JSONObject().put("list",list).put("removed",1).put("xuid",xuid.trim());}
 static JSONObject socialRemoveAll(JSONObject account,String list)throws Exception{
  if(!socialListOk(list))throw new Exception("Unknown list.");
  int removed=0;
  for(int guard=0;guard<100000;guard++){
   JSONObject current=socialPage(account,list,0);
   JSONArray people=current.getJSONArray("people");
   if(people.length()==0){
    if(!list.equals("followers")){
     // Social page one may hold only the other list; collect all matches, then remove.
     List<String> all=new ArrayList<>();Set<String> seen=new HashSet<>();
     JSONObject walk=current;int pages=0;
     while(walk.optBoolean("hasMore")&&pages<200){
      walk=socialPage(account,list,walk.getInt("nextSkip"));pages++;
      JSONArray rows=walk.getJSONArray("people");
      for(int i=0;i<rows.length();i++){String x=rows.getJSONObject(i).getString("xuid");if(seen.add(x))all.add(x);}}
     for(int start=0;start<all.size();start+=10){
      socialRemoveChunk(account,all.subList(start,Math.min(start+10,all.size())));
      removed+=Math.min(10,all.size()-start);
      if(start+10<all.size())Thread.sleep(2000);}}
    break;}
   List<String> xuids=new ArrayList<>();
   for(int i=0;i<people.length();i++)xuids.add(people.getJSONObject(i).getString("xuid"));
   for(int start=0;start<xuids.size();start+=10){
    socialRemoveChunk(account,xuids.subList(start,Math.min(start+10,xuids.size())));
    removed+=Math.min(10,xuids.size()-start);
    Thread.sleep(2000);}}
  return new JSONObject().put("list",list).put("removed",removed);}
 static String scidValue(JSONObject title,JSONObject detail){
  String direct=title.optString("serviceConfigId");
  if(direct.isEmpty()&&title.opt("scid") instanceof String)direct=title.optString("scid");
  if(!direct.isEmpty())return direct;
  JSONObject scid=title.optJSONObject("scid");
  if(scid!=null)for(String key:new String[]{"scid","serviceConfigId","serviceConfigID","value","id"}){
   String nested=scid.optString(key);if(!nested.isEmpty())return nested;}
  if(detail!=null)for(String key:new String[]{"serviceConfigId","serviceConfigID","scid"}){
   String from=detail.optString(key);if(!from.isEmpty())return from;}
  return "";
 }
 static JSONObject titleList(JSONObject account,String xuid)throws Exception{
  String value=xuid.trim().isEmpty()?account.getString("xuid"):Core.numeric(xuid.trim());
  JSONObject root=Net.xbox("https://titlehub.xboxlive.com/users/xuid("+value+")/titles/titlehistory/decoration/detail,scid",auth(account),"2","GET",null);
  JSONArray titles=root.optJSONArray("titles");
  if(titles==null)throw new Exception("Xbox did not return a title list for that profile.");
  JSONArray out=new JSONArray();
  for(int i=0;i<titles.length();i++){JSONObject t=titles.getJSONObject(i);
   String id=t.optString("titleId");if(id.isEmpty())continue;
   JSONObject detail=t.optJSONObject("detail");
   String product=t.optString("productId");
   if(product.isEmpty()&&detail!=null)product=detail.optString("productId");
   if(product.isEmpty())product=t.optString("pfn");
   out.put(new JSONObject().put("titleId",id).put("name",t.optString("name"))
    .put("productId",product).put("scid",scidValue(t,detail)));}
  return new JSONObject().put("results",out);
 }
 static String serviceConfigID(JSONObject account,String titleId)throws Exception{
  String value=Core.numeric(titleId.trim());
  JSONObject root=Net.xbox("https://achievements.xboxlive.com/users/xuid("+account.getString("xuid")+")/achievements?titleId="+value+"&maxItems=1",auth(account),"4","GET",null);
  JSONArray rows=root.optJSONArray("achievements");
  if(rows!=null)for(int i=0;i<rows.length();i++){String scid=rows.getJSONObject(i).optString("serviceConfigId");
   if(!scid.isEmpty())return scid;}
  throw new Exception("Xbox returned no SCID for that game.");
 }
 static String validScid(String scid)throws Exception{
  String value=scid.trim();
  try{UUID.fromString(value);}catch(Exception e){throw new Exception("Enter a valid SCID (a UUID) for the game.");}
  return value;
 }
 static JSONArray parsePosts(JSONObject root)throws Exception{
  JSONArray handles=root.optJSONArray("handles");
  if(handles==null)handles=root.optJSONArray("results");
  JSONArray out=new JSONArray();
  if(handles==null)return out;
  for(int i=0;i<handles.length();i++){JSONObject h=handles.getJSONObject(i);
   JSONObject ref=h.optJSONObject("sessionRef");if(ref==null)ref=new JSONObject();
   String scid=ref.optString("scid"),name=ref.optString("name");
   if(scid.isEmpty()||name.isEmpty())continue;
   String template=ref.optString("templateName",ref.optString("template"));
   if(!template.isEmpty()&&!template.equals("global(lfg)"))continue;
   JSONObject info=h.optJSONObject("relatedInfo");if(info==null)info=new JSONObject();
   String description="";
   JSONObject described=info.optJSONObject("description");
   if(described!=null)description=described.optString("text");
   if(description.isEmpty()&&info.opt("description") instanceof String)description=info.optString("description");
   if(description.isEmpty())description=h.optString("description");
   String owner="";
   JSONArray owners=info.optJSONArray("sessionOwners");
   if(owners!=null&&owners.length()>0)owner=owners.optString(0);
   if(owner.isEmpty())owner=h.optString("ownerXuid",info.optString("hostXuid"));
   out.put(new JSONObject().put("handleId",h.optString("id")).put("sessionName",name)
    .put("scid",scid).put("description",description).put("ownerXuid",owner));}
  return out;
 }
 static JSONObject lfgSearch(JSONObject account,String scid)throws Exception{
  String value=validScid(scid);
  JSONObject body=new JSONObject().put("type","search").put("scid",value)
   .put("templateName","global(lfg)").put("filter","session/roles/lfg/confirmed/needs gt 0")
   .put("orderBy","suggestedLfg desc").put("followed",false).put("includeScheduled",true)
   .put("communicatePermissionRequired",true);
  JSONObject root=Net.xbox("https://sessiondirectory.xboxlive.com/handles/query?include=relatedInfo",auth(account),"107","POST",body);
  return new JSONObject().put("results",parsePosts(root));
 }
 static JSONObject lfgCreate(JSONObject account,String scid,String description)throws Exception{
  String value=validScid(scid),text=description.trim();
  if(text.isEmpty()||text.length()>200)throw new Exception("Write a post description (up to 200 characters).");
  String name=UUID.randomUUID().toString();
  JSONArray changeTypes=new JSONArray();
  for(String c:new String[]{"membersList","membersStatus","joinability","customProperty","membersCustomProperty","roles","scheduledtime"})changeTypes.put(c);
  JSONObject system=new JSONObject().put("active",true).put("connection",UUID.randomUUID().toString())
   .put("subscription",new JSONObject().put("id",UUID.randomUUID().toString()).put("changeTypes",changeTypes))
   .put("secondarySubscriptions",new JSONObject().put(UUID.randomUUID().toString(),
    new JSONObject().put("changeTypes",changeTypes).put("rta",new JSONObject().put("connection",UUID.randomUUID().toString()))));
  JSONObject member=new JSONObject().put("properties",new JSONObject().put("system",system))
   .put("constants",new JSONObject().put("system",new JSONObject().put("xuid",account.getString("xuid")).put("initialize",true)));
  JSONObject session=new JSONObject()
   .put("members",new JSONObject().put("me",member))
   .put("properties",new JSONObject().put("system",new JSONObject()
    .put("joinRestriction","followed").put("readRestriction","followed")
    .put("searchHandleVisibility","xboxlive")
    .put("description",new JSONObject().put("text",text).put("locale","en"))))
   .put("roleTypes",new JSONObject().put("lfg",new JSONObject().put("ownerManaged",true)
    .put("roles",new JSONObject().put("confirmed",new JSONObject().put("target",3).put("max",15)))));
  Net.xbox("https://sessiondirectory.xboxlive.com/serviceconfigs/"+value+"/sessiontemplates/global(lfg)/sessions/"+name,auth(account),"107","PUT",session);
  JSONObject handle=new JSONObject()
   .put("searchAttributes",new JSONObject().put("tags",new JSONArray()).put("achievementIds",new JSONArray()).put("locale","en"))
   .put("sessionRef",new JSONObject().put("scid",value).put("templateName","global(lfg)").put("name",name))
   .put("type","search").put("version",1);
  JSONArray posts=parsePosts(Net.xbox("https://sessiondirectory.xboxlive.com/handles",auth(account),"107","POST",handle));
  if(posts.length()>0)return new JSONObject().put("post",posts.getJSONObject(0));
  return new JSONObject().put("post",new JSONObject().put("handleId","").put("sessionName",name)
   .put("scid",value).put("description",text).put("ownerXuid",account.getString("xuid")));
 }
 static JSONObject lfgDelete(JSONObject account,JSONObject post)throws Exception{
  String owner=post.optString("ownerXuid");
  if(!owner.isEmpty()&&!owner.equals(account.getString("xuid")))throw new Exception("You can only delete your own LFG posts.");
  String handle=post.optString("handleId");
  if(!handle.isEmpty())Net.xbox("https://sessiondirectory.xboxlive.com/handles/"+handle,auth(account),"107","DELETE",null);
  Net.xbox("https://sessiondirectory.xboxlive.com/serviceconfigs/"+validScid(post.getString("scid"))
   +"/sessiontemplates/global(lfg)/sessions/"+post.getString("sessionName")+"/members/me",auth(account),"107","DELETE",null);
  return new JSONObject().put("message","Post deleted.");
 }
 // Tile key mirrors Xbox360Gamerpic.tileKey: title hex + pic ID zero-padded to 8, twice.
 static String tileKey(String title,String pic)throws Exception{
  String t=title.trim(),p=pic.trim();
  if(t.isEmpty()||p.isEmpty())throw new Exception("Could not parse a title ID and pic ID from that link.");
  if(p.length()>8)throw new Exception("Pic ID "+p+" is longer than 8 characters.");
  String padded="00000000".substring(p.length())+p;
  return t+padded+padded;
 }
 static String[] parseTileKey(String key){
  if(key==null)return null;
  String text=key.replace("\0","").trim();
  if(text.length()<=16)return null;
  String tail=text.substring(text.length()-16);
  String first=tail.substring(0,8),second=tail.substring(8);
  if(!first.equals(second)||!first.matches("[0-9a-fA-F]{8}"))return null;
  String title=text.substring(0,text.length()-16);
  if(title.isEmpty())return null;
  String pic=first.replaceFirst("^0+","");
  return new String[]{title,pic.isEmpty()?"0":pic};
 }
 static String picUrl(String value){
  if(value==null)return "";
  String text=value.trim();
  if(text.startsWith("//"))text="https:"+text;
  try{java.net.URL url=new java.net.URL(text);
   if(!url.getProtocol().equals("https")&&!url.getProtocol().equals("http"))return "";
   if(url.getHost()==null||url.getHost().isEmpty()||url.getUserInfo()!=null)return "";
   return new java.net.URL("https",url.getHost(),url.getPort(),url.getFile()).toString();
  }catch(Exception e){return "";}
 }
 static JSONObject copiedDecision(String gamertag,Map<String,String> settings)throws Exception{
  String tag=settings.getOrDefault("Gamertag","").trim();
  if(tag.isEmpty())tag=gamertag;
  String[] tile=parseTileKey(settings.getOrDefault("Xbox360Gamerpic",""));
  if(tile!=null)return new JSONObject().put("gamertag",tag).put("kind","tile")
   .put("tileKey",tileKey(tile[0],tile[1]))
   .put("image","https://assets.xboxgamer.pics/titles/"+tile[0]+"/"+tile[1]+".png");
  for(String key:new String[]{"PublicGamerpic","GameDisplayPicRaw"}){
   String url=picUrl(settings.getOrDefault(key,""));
   if(!url.isEmpty())return new JSONObject().put("gamertag",tag).put("kind","public")
    .put("url",url).put("image",url);
  }
  throw new Exception("No gamerpic found for that gamertag.");
 }
 static JSONObject copiedGamerpic(JSONObject account,String gamertag)throws Exception{
  String tag=gamertag.trim();
  if(tag.isEmpty()||tag.length()>64)throw new Exception("Enter a gamertag.");
  String query="settings=Gamertag,GameDisplayPicRaw,Xbox360Gamerpic,PublicGamerpic";
  JSONObject root;
  try{root=Net.xbox("https://profile.xboxlive.com/users/gt("+Net.enc(tag)+")/profile/settings?"+query,auth(account),"2","GET",null);}
  catch(Net.HttpFailure e){
   if(e.status==403)throw new Exception("That profile is private.");
   try{root=Net.xbox("https://profile.xboxlive.com/users/xuid("+avatarXuid(account,tag)+")/profile/settings?"+query,auth(account),"2","GET",null);}
   catch(Net.HttpFailure f){
    if(f.status==403)throw new Exception("That profile is private.");
    throw new Exception("Gamertag not found.");}}
  JSONArray users=root.optJSONArray("profileUsers");
  if(users==null||users.length()==0)throw new Exception("Gamertag not found.");
  Map<String,String> settings=new HashMap<>();
  JSONArray rows=users.getJSONObject(0).optJSONArray("settings");
  if(rows!=null)for(int i=0;i<rows.length();i++){
   JSONObject row=rows.getJSONObject(i);
   settings.put(row.optString("id"),row.isNull("value")?"":row.optString("value"));}
  return copiedDecision(tag,settings);
 }
 static JSONObject gamerpicLookup(JSONObject account,String gamertag)throws Exception{
  JSONObject found=copiedGamerpic(account,gamertag);
  return new JSONObject().put("gamertag",found.getString("gamertag"))
   .put("image",found.getString("image")).put("kind",found.getString("kind"));
 }
 static JSONObject copyGamerpic(JSONObject account,String gamertag)throws Exception{
  JSONObject found=copiedGamerpic(account,gamertag);
  String batch="https://profile.xboxlive.com/users/me/profile/settings/batch";
  if(found.getString("kind").equals("tile")){
   Net.xbox(batch,auth(account),"2","POST",
    new JSONObject().put("settings",new JSONArray().put(new JSONObject().put("userSetting",
     new JSONObject().put("id","Xbox360Gamerpic").put("value",found.getString("tileKey")+"\0")))));
   Net.xbox(batch,auth(account),"2","POST",
    new JSONObject().put("settings",new JSONArray().put(new JSONObject().put("userSetting",
     new JSONObject().put("id","PublicGamerpic").put("value","")))));
  }else{
   Net.xbox(batch,auth(account),"2","POST",
    new JSONObject().put("settings",new JSONArray().put(new JSONObject().put("userSetting",
     new JSONObject().put("id","PublicGamerpic").put("value",found.getString("url"))))));
   Net.xbox(batch,auth(account),"2","POST",
    new JSONObject().put("settings",new JSONArray().put(new JSONObject().put("userSetting",
     new JSONObject().put("id","Xbox360Gamerpic").put("value","")))));
  }
  return new JSONObject().put("message","Gamerpic set. It can take a little while to show everywhere.");
 }
 static Map<String,String> profileSettings(JSONObject account,String user,String settings)throws Exception{
  JSONObject root;
  try{root=Net.xbox("https://profile.xboxlive.com/users/"+user+"/profile/settings?settings="+settings,auth(account),"2","GET",null);}
  catch(Net.HttpFailure e){
   if(e.status==403)throw new Exception("That profile is private.");
   throw e;}
  JSONArray users=root.optJSONArray("profileUsers");
  if(users==null||users.length()==0)throw new Exception("Xbox did not return profile data.");
  Map<String,String> out=new HashMap<>();
  JSONArray rows=users.getJSONObject(0).optJSONArray("settings");
  if(rows!=null)for(int i=0;i<rows.length();i++){
   JSONObject row=rows.getJSONObject(i);
   out.put(row.optString("id"),row.isNull("value")?"":row.optString("value"));}
  return out;
 }
 static JSONObject profileText(JSONObject account)throws Exception{
  Map<String,String> settings=profileSettings(account,"me","Bio,Location");
  return new JSONObject().put("bio",settings.getOrDefault("Bio",""))
   .put("location",settings.getOrDefault("Location",""));
 }
 static void saveProfileText(JSONObject account,String bio,String location)throws Exception{
  String batch="https://profile.xboxlive.com/users/me/profile/settings/batch";
  Net.xbox(batch,auth(account),"2","POST",
   new JSONObject().put("settings",new JSONArray().put(new JSONObject().put("userSetting",
    new JSONObject().put("id","Bio").put("value",bio)))));
  Net.xbox(batch,auth(account),"2","POST",
   new JSONObject().put("settings",new JSONArray().put(new JSONObject().put("userSetting",
    new JSONObject().put("id","Location").put("value",location)))));
 }
 static JSONObject profileSave(JSONObject account,String bio,String location)throws Exception{
  saveProfileText(account,bio,location);
  return new JSONObject().put("bio",bio).put("location",location)
   .put("message","Profile saved. It can take a little while to show everywhere.");
 }
 static JSONObject copiedProfile(JSONObject account,String gamertag)throws Exception{
  String tag=gamertag.trim();
  if(tag.isEmpty()||tag.length()>64)throw new Exception("Enter a gamertag.");
  String query="Gamertag,Bio,Location,GameDisplayPicRaw,Xbox360Gamerpic,PublicGamerpic";
  Map<String,String> settings;
  try{settings=profileSettings(account,"gt("+Net.enc(tag)+")",query);}
  catch(Exception e){
   if(e.getMessage()!=null&&e.getMessage().contains("private"))throw e;
   try{settings=profileSettings(account,"xuid("+avatarXuid(account,tag)+")",query);}
   catch(Exception f){
    if(f.getMessage()!=null&&f.getMessage().contains("private"))throw f;
    throw new Exception("Gamertag not found.");}}
  String name=settings.getOrDefault("Gamertag","").trim();
  JSONObject out=new JSONObject().put("gamertag",name.isEmpty()?tag:name)
   .put("bio",settings.getOrDefault("Bio",""))
   .put("location",settings.getOrDefault("Location",""));
  try{
   JSONObject pic=copiedDecision(tag,settings);
   out.put("image",pic.getString("image")).put("kind",pic.getString("kind"));
  }catch(Exception ignored){}
  return out;
 }
 static JSONObject copyProfile(JSONObject account,String gamertag)throws Exception{
  JSONObject found=copiedProfile(account,gamertag);
  saveProfileText(account,found.getString("bio"),found.getString("location"));
  if(found.has("kind"))copyGamerpic(account,found.getString("gamertag"));
  return found.put("message","Profile copied from "+found.getString("gamertag")
   +". It can take a little while to show everywhere.");
 }
 static JSONObject setGamerpic(JSONObject account,String title,String pic)throws Exception{
  String key=tileKey(title,pic);
  Net.xbox("https://profile.xboxlive.com/users/me/profile/settings/batch",auth(account),"2","POST",
   new JSONObject().put("settings",new JSONArray().put(new JSONObject().put("userSetting",
    new JSONObject().put("id","Xbox360Gamerpic").put("value",key+"\0")))));
  Net.xbox("https://profile.xboxlive.com/users/me/profile/settings/batch",auth(account),"2","POST",
   new JSONObject().put("settings",new JSONArray().put(new JSONObject().put("userSetting",
    new JSONObject().put("id","PublicGamerpic").put("value","")))));
  return new JSONObject().put("message","Gamerpic set. It can take a little while to show everywhere.");
 }

 static String avatarXuid(JSONObject account,String gamertag)throws Exception{
  String tag=gamertag.trim();
  if(tag.isEmpty()||tag.length()>64)throw new Exception("Enter a gamertag.");
  JSONObject manifest=Net.xbox("https://avatar.xboxlive.com/users/gt("+Net.enc(tag)+")/avatar/manifest",auth(account),"2","GET",null)
   .optJSONObject("manifest");
  String xuid=manifest==null?"":manifest.optString("xuid");
  if(!xuid.matches("[0-9]+"))throw new Exception("Gamertag not found.");
  return xuid;}
 static String resolveGamertag(JSONObject account,String gamertag)throws Exception{
  String tag=gamertag.trim();
  if(tag.isEmpty()||tag.length()>64)throw new Exception("Enter a gamertag.");
  try{
   JSONArray found=profiles(Net.xbox("https://profile.xboxlive.com/users/gt("+Net.enc(tag)+")/profile/settings?settings=Gamertag",auth(account),"2","GET",null));
   if(found.length()>0)return found.getJSONObject(0).getString("xuid");}
  catch(Exception ignored){}
  return avatarXuid(account,tag);}
 static String firstText(JSONObject entry,String... keys){
  for(String key:keys){String value=entry.optString(key);if(!value.isEmpty())return value;}
  return "";}
 static long firstNumber(JSONObject entry,String... keys){
  for(String key:keys){
   Object value=entry.opt(key);
   if(value instanceof Number)return ((Number)value).longValue();
   if(value instanceof String){try{return Long.parseLong((String)value);}catch(Exception ignored){}}}
  return -1;}
 static JSONObject followCard(JSONObject root,String xuid,String gamertag,boolean isFollowing)throws Exception{
  JSONArray people=root.optJSONArray("people");
  JSONObject entry=people!=null&&people.length()>0?people.getJSONObject(0):root;
  String tag=firstText(entry,"gamertag","modernGamertag","uniqueModernGamertag","displayName");
  String presence=firstText(entry,"presenceText","presenceState");
  if(presence.isEmpty()){
   JSONObject detail=entry.optJSONObject("presenceDetail");
   if(detail!=null)presence=firstText(detail,"presenceText","state","status");}
  JSONObject card=new JSONObject().put("xuid",xuid)
   .put("gamertag",tag.isEmpty()?gamertag:tag)
   .put("gamerpic",firstText(entry,"displayPicRaw","gamerpic","displayPicUrlRaw"))
   .put("presence",presence).put("isFollowing",isFollowing);
  long score=firstNumber(entry,"gamerScore","gamerscore","Gamerscore");
  if(score>=0)card.put("gamerscore",score);
  long followers=firstNumber(entry,"followerCount","followersCount","followers");
  if(followers>=0)card.put("followers",followers);
  long following=firstNumber(entry,"followingCount","followedCount","following");
  if(following>=0)card.put("following",following);
  long friends=firstNumber(entry,"friendCount","friendsCount","friends");
  if(friends>=0)card.put("friends",friends);
  return card;}
 static String followUrl(String me,String target){
  return "https://social.xboxlive.com/users/xuid("+me+")/people/xuid("+target+")?app_name=xbox_on_windows&app_ctx=user_profile";}
 static JSONObject followSearch(JSONObject account,String gamertag)throws Exception{
  String tag=gamertag.trim();
  String xuid=resolveGamertag(account,tag);
  if(xuid.equals(account.optString("xuid")))throw new Exception("That is your account.");
  JSONObject root=Net.xbox("https://peoplehub.xboxlive.com/users/me/people/xuids("+xuid+")/decoration/detail,preferredColor,presenceDetail",auth(account),"5","GET",null);
  boolean following=true;
  try{Net.xbox(followUrl(account.getString("xuid"),xuid),auth(account),"2","GET",null);}
  catch(Net.HttpFailure e){if(e.status==404)following=false;else throw e;}
  return followCard(root,xuid,tag,following);}
 static JSONObject followSet(JSONObject account,String xuid,boolean follow)throws Exception{
  String target=Core.numeric(xuid.trim());
  if(target.equals(account.optString("xuid")))throw new Exception("That is your account.");
  Net.xbox(followUrl(account.getString("xuid"),target),auth(account),"2",follow?"PUT":"DELETE",null);
  return new JSONObject().put("xuid",target).put("isFollowing",follow);}
}
