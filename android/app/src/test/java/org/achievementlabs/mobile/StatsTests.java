package org.achievementlabs.mobile;
import org.junit.*;import static org.junit.Assert.*;import org.json.*;
import java.io.File;import java.math.BigInteger;import java.net.URL;import java.nio.file.*;
import java.security.*;import java.security.spec.ECGenParameterSpec;import java.util.*;
public class StatsTests {
 static final String SCID7="00000000-0000-0000-0000-000000000007",SCID8="00000000-0000-0000-0000-000000000008";
 KeyPair keys;File folder;Map<String,byte[]> served=new HashMap<>();
 List<String> xboxCalls=new ArrayList<>();JSONObject patchBody;String patchVersion,patchUrl;
 String killsValue="3";long killsRevision=100;int userStatsStatus=200;
 JSONObject account;

 @Before public void setup()throws Exception{
  KeyPairGenerator g=KeyPairGenerator.getInstance("EC");g.initialize(new ECGenParameterSpec("secp256r1"));
  keys=g.generateKeyPair();CatalogFeed.publicKey=Base64.getEncoder().encodeToString(keys.getPublic().getEncoded());
  folder=Files.createTempDirectory("stats").toFile();
  account=new JSONObject().put("xuid","123").put("authorization","XBL3.0 x=1;token");
 }
 @After public void restore(){CatalogFeed.publicKey=CatalogFeed.PUBLIC_KEY;}

 byte[] sign(byte[] data)throws Exception{
  Signature s=Signature.getInstance("SHA256withECDSA");s.initSign(keys.getPrivate());s.update(data);
  byte[] der=s.sign();int rl=der[3],sl=der[5+rl];byte[] raw=new byte[64];
  copy(der,4,rl,raw,0);copy(der,6+rl,sl,raw,32);
  return (Base64.getEncoder().encodeToString(raw)+"\n").getBytes("US-ASCII");
 }
 static void copy(byte[] der,int at,int length,byte[] raw,int to){
  byte[] v=new BigInteger(1,Arrays.copyOfRange(der,at,at+length)).toByteArray();
  int skip=v.length>32?v.length-32:0;
  System.arraycopy(v,skip,raw,to+32-(v.length-skip),v.length-skip);
 }

 static JSONObject request(String event,String scid,String title,String field)throws Exception{
  String data="{\"baseType\":\"Microsoft.XboxLive.InGame\",\"baseData\":{\"name\":\""+event
   +"\",\"serviceConfigId\":\""+scid+"\",\"playerSessionId\":\"REPLACESESSIONGUID\",\"titleId\":\""+title
   +"\",\"userId\":\"REPLACEXUID\",\"ver\":1,\"properties\":{},\"measurements\":{\""+field+"\":\"STATPAYLOADINPUT\"}}}";
  return new JSONObject()
   .put("EventName",new JSONObject().put("ReplacementType","Replace").put("Target","REPLACEEVENTNAME").put("Replacement",event))
   .put("Metadata",new JSONObject().put("ReplacementType","Replace").put("Target","REPLACEMETADATA").put("Replacement","{\"policies\":0}"))
   .put("Data",new JSONObject().put("ReplacementType","Replace").put("Target","REPLACEDATA").put("Replacement",data));
 }
 static byte[] eventBundle()throws Exception{
  String template="{\"ver\":\"4.0\",\"name\":\"REPLACEEVENTNAME\",\"time\":\"REPLACETIME\","
   +"\"ext\":{\"utc\":{\"seq\":REPLACESEQ},\"metadata\":REPLACEMETADATA},\"data\":REPLACEDATA}";
  JSONObject stats=new JSONObject().put("TitleName","Seven").put("ServiceConfigId",SCID7)
   .put("StatsMode","EventBased").put("StatTemplate",template)
   .put("Stats",new JSONObject()
    .put("AddGold.Value",new JSONObject().put("Type","Integer").put("PayloadField","Value")
     .put("SuggestedValue",22).put("DisplayName","Total Gold [Value]")
     .put("Request1",request("AddGold",SCID7,"7","Value")))
    .put("SetName.Id",new JSONObject().put("Type","String").put("PayloadField","Id")
     .put("SuggestedValue","").put("DisplayName","Name [Id]")
     .put("Request1",request("SetName",SCID7,"7","Id")))
    .put("Legacy.Value",new JSONObject().put("Type","Integer").put("PayloadField","Value")
     .put("SuggestedValue","").put("DisplayName","Legacy [Value]")
     .put("Request1",legacyRequest())));
  return Core.utf(new JSONObject().put("titleId","7").put("revision",2).put("data",JSONObject.NULL)
   .put("template",template).put("stats",stats).toString());
 }
 static JSONObject legacyRequest()throws Exception{
  JSONObject r=request("Legacy",SCID7,"7","Value");
  JSONObject data=r.getJSONObject("Data");
  data.put("Replacement",data.getString("Replacement").replace("\"STATPAYLOADINPUT\"","REPLACEVALUE"));
  return r;
 }
 static byte[] titleBundle()throws Exception{
  JSONObject stats=new JSONObject().put("TitleName","Eight").put("ServiceConfigId",SCID8)
   .put("StatsMode","Event").put("Stats",new JSONObject());
  return Core.utf(new JSONObject().put("titleId","8").put("revision",2).put("data",JSONObject.NULL)
   .put("template","{}").put("stats",stats).toString());
 }
 void publish(int revision)throws Exception{
  JSONObject titles=new JSONObject(),statsTitles=new JSONObject();
  for(String[] spec:new String[][]{{"7","Seven"},{"8","Eight"}}){
   byte[] bundle=spec[0].equals("7")?eventBundle():titleBundle();
   String sha=Core.hash(bundle),path="titles/"+spec[0]+"."+sha.substring(0,12)+".json";
   JSONObject entry=new JSONObject().put("name",spec[1]).put("path",path)
    .put("sha256",sha).put("size",bundle.length).put("revision",2);
   // Seven lives only in titles; Eight is duplicated, statsTitles wins.
   titles.put(spec[0],spec[0].equals("8")
    ?new JSONObject(entry.toString()).put("name","Eight (titles copy)"):entry);
   if(spec[0].equals("8"))statsTitles.put(spec[0],entry);
   served.put(Stats.BASE+path,bundle);
  }
  byte[] manifest=Core.utf(new JSONObject().put("schema",1).put("revision",revision)
   .put("generatedUtc","2026-12-15T00:00:00Z").put("titles",titles)
   .put("statsTitles",statsTitles).toString());
  served.put(Stats.MANIFEST,manifest);served.put(Stats.SIGNATURE,sign(manifest));
 }
 Stats stats(){
  return new Stats(folder,(url,limit)->{
   byte[] b=served.get(url);if(b==null)throw new Exception("offline");
   if(b.length>limit)throw new Exception("too large");return b;
  },(url,auth,version,method,body)->{
   xboxCalls.add(method+" "+version+" "+url);
   if(userStatsStatus!=200&&url.endsWith("/stats"))
    throw new Net.HttpFailure(userStatsStatus,"HTTP "+userStatsStatus);
   if(url.contains("titlehub.xboxlive.com")){
    if(body!=null&&body.optJSONArray("TitleIds")!=null
     &&!"7".equals(body.getJSONArray("TitleIds").optString(0)))
     return new JSONObject().put("titles",new JSONArray());
    return new JSONObject().put("titles",new JSONArray().put(new JSONObject()
     .put("titleId","7").put("scid",new JSONObject().put("scid",SCID7))
     .put("stats",new JSONArray()
      .put(new JSONObject().put("statName","Total Gold").put("displayValue","9"))
      .put(new JSONObject().put("statisticName","Name").put("currentValue","hub-name")))));}

   if(url.equals("https://userstats.xboxlive.com/batch"))
    return new JSONObject().put("statListsCollection",new JSONArray().put(new JSONObject()
     .put("xuid","123").put("stats",new JSONArray()
      .put(new JSONObject().put("name","AddGold").put("titleId",7).put("value",5)))));
   if(url.contains("/scids/"+SCID7+"/stats"))
    return new JSONObject().put("stats",new JSONArray()
     .put(new JSONObject().put("name","AddGold").put("value",5)));
   if(url.contains("/scids/"+SCID8+"/stats/Kills")){
    return new JSONObject().put("name","Kills").put("value",killsValue)
     .put("metadata",new JSONObject().put("revision",killsRevision));
   }
   if(url.contains("/scids/"+SCID8+"/stats"))
    return new JSONObject().put("stats",new JSONArray()
     .put(new JSONObject().put("name","Kills").put("value",3).put("type","Integer"))
     .put(new JSONObject().put("name","Ratio").put("value",1.5).put("type","Double")));
   if(url.startsWith("https://statswrite.xboxlive.com/")){
    patchUrl=url;patchVersion=version;patchBody=body;
    killsValue=body.getJSONObject("stats").getJSONObject("title")
     .getJSONObject("Kills").getString("value");
    killsRevision=body.getLong("revision");
    return new JSONObject();
   }
   throw new Net.HttpFailure(404,"HTTP 404");
  });
 }

 @Test public void v1PathsArePublicDataWithoutCredentials()throws Exception{
  assertTrue(Net.publicData(new URL(Stats.MANIFEST)));
  assertTrue(Net.publicData(new URL(Stats.SIGNATURE)));
  assertTrue(Net.publicData(new URL(Stats.BASE+"titles/7.0123456789ab.json")));
  assertFalse(Net.publicData(new URL(Stats.BASE+"titles/7.json")));
  assertFalse(Net.publicData(new URL("https://xannie12.github.io/mobile-catalog/v1/other.json")));
 }

 @Test public void eventStatsLoadCurrentAndBuildTypedPayloads()throws Exception{
  publish(2);Stats stats=stats();
  assertEquals("Seven",stats.entry("7",false).getString("name"));
  assertEquals("Eight",stats.entry("8",false).getString("name"));
  JSONObject loaded=stats.load(account,"7",false);
  assertTrue(loaded.getBoolean("supported"));assertEquals("event",loaded.getString("mode"));
  JSONObject gold=loaded.getJSONArray("stats").getJSONObject(0);
  assertEquals("AddGold.Value",gold.getString("name"));
  assertEquals("5",gold.getString("current"));assertEquals("22",gold.getString("suggested"));
  assertTrue(stats.isEvent("7"));assertFalse(stats.isEvent("8"));
  List<String> payloads=stats.eventPayloads(account,"7","AddGold.Value","42");
  assertEquals(1,payloads.size());
  assertTrue(payloads.get(0).contains("\"Value\":42"));
  assertFalse(payloads.get(0).contains("STATPAYLOADINPUT"));
  assertFalse(payloads.get(0).contains("REPLACE"));
  assertEquals("7",new JSONObject(payloads.get(0)).getJSONObject("data")
   .getJSONObject("baseData").getString("titleId"));
  assertEquals("AddGold",new JSONObject(payloads.get(0)).getString("name"));
  assertEquals("AddGold",new JSONObject(payloads.get(0))
   .getJSONObject("data").getJSONObject("baseData").getString("name"));
  JSONObject metadata=new JSONObject(payloads.get(0)).getJSONObject("ext")
   .getJSONObject("metadata");
  assertEquals(0,metadata.getInt("policies"));
  assertEquals(4,metadata.getJSONObject("f").getJSONObject("baseData")
   .getJSONObject("f").getJSONObject("measurements").getJSONObject("f")
   .getInt("Value"));
  assertTrue(stats.eventPayloads(account,"7","Legacy.Value","7").get(0).contains("\"Value\":7"));
  String named=stats.eventPayloads(account,"7","SetName.Id","a\"b").get(0);
  assertTrue(named.contains("\"Id\":\"a\\\"b\""));
  try{stats.eventPayloads(account,"7","AddGold.Value","1.5");fail("Integer stat must reject decimals");}
  catch(Exception expected){assertEquals("Enter a whole number.",expected.getMessage());}
 }

 @Test public void metadataFieldSchema()throws Exception{
  // 1001 Spikes discriminating test case: bare NumDeaths event,
  // measurements Value, metadata f schema present.
  JSONObject schema=Stats.metadataFieldSchema(new JSONObject(
   "{\"name\":\"NumDeaths\",\"properties\":{},\"measurements\":{\"Value\":7}}"),7L);
  JSONObject sections=schema.getJSONObject("baseData").getJSONObject("f");
  assertEquals(4,sections.getJSONObject("measurements").getJSONObject("f").getInt("Value"));
  assertFalse(sections.has("properties"));
  JSONObject propertySchema=Stats.metadataFieldSchema(new JSONObject(
   "{\"properties\":{\"Value\":\"390152200\"},\"measurements\":{}}"),"390152200");
  assertEquals(4,propertySchema.getJSONObject("baseData").getJSONObject("f")
   .getJSONObject("properties").getJSONObject("f").getInt("Value"));
  assertNull(Stats.metadataFieldSchema(new JSONObject(),1L));
 }

 @Test public void collectMatchesRealShapedSources()throws Exception{
  // GTA-shaped: batch names, TitleHub display labels, dictionary section.
  Map<String,String> values=new LinkedHashMap<>(),types=new HashMap<>(),originals=new HashMap<>();
  Stats.collect(new JSONObject("{\"statListsCollection\":[{\"stats\":[{\"name\":\"HighestRankMP\",\"value\":120},{\"name\":\"MPPLYTOTALEVC\",\"value\":\"390152196\"}]}]}"),values,types,originals,0);
  Stats.collect(new JSONObject("{\"stats\":[{\"statName\":\"Arch Enemy In GTA Online\",\"displayValue\":\"ST4NCEH4RRY\"}]}"),values,types,originals,0);
  Stats.collect(new JSONObject("{\"stats\":{\"title\":{\"STARSATTAINED\":{\"value\":0}}}}"),values,types,originals,0);
  JSONObject rank=new JSONObject().put("DisplayName","Character Rank In GTA Online [Rank]");
  JSONObject arch=new JSONObject().put("DisplayName","Arch Enemy In GTA Online [Value]");
  assertEquals("120",Stats.currentFor("HighestRankMP",rank,values));
  assertEquals("390152196",Stats.currentFor("MPPLYTOTALEVC",null,values));
  assertEquals("ST4NCEH4RRY",Stats.currentFor("ARCHENEMY",arch,values));
  assertEquals("0",Stats.currentFor("STARSATTAINED",null,values));
  assertNull(Stats.currentFor("TOTALCASHEARNED",null,values));
  // Nested properties.value is a value carrier, not a stat named "value".
  Stats.collect(new JSONObject("{\"stats\":[{\"name\":\"BestScore\",\"properties\":{\"value\":\"9.5\"}}]}"),values,types,originals,0);
  assertEquals("9.5",Stats.currentFor("BestScore",null,values));
  assertFalse(values.containsKey("value"));
 }

 @Test public void userStatsList404IsEmptyAndOtherErrorsSurface()throws Exception{
  publish(2);Stats stats=stats();
  // No SCID userstats record: not an error, and batch/TitleHub values
  // still fill current values.
  userStatsStatus=404;
  JSONObject loaded=stats.load(account,"7",false);
  assertTrue(loaded.getBoolean("supported"));
  assertEquals("",loaded.getString("error"));
  assertEquals("5",loaded.getJSONArray("stats").getJSONObject(0).getString("current"));
  JSONObject title=stats.load(account,"8",false);
  assertTrue(title.getBoolean("supported"));
  assertEquals(0,title.getJSONArray("stats").length());
  // A failing SCID list no longer blanks current values: batch and
  // TitleHub sources still answer, and no error surfaces.
  userStatsStatus=500;
  JSONObject failed=stats.load(account,"7",false);
  assertTrue(failed.getBoolean("supported"));
  assertTrue(failed.getJSONArray("stats").length()>0);
  assertEquals("",failed.getString("error"));
  assertEquals("5",failed.getJSONArray("stats").getJSONObject(0).getString("current"));
  assertTrue(failed.getString("diagnostics").contains("matched"));
 }

 @Test public void titleStatsDiscoverWriteAndReadBack()throws Exception{
  publish(2);Stats stats=stats();
  JSONObject loaded=stats.load(account,"8",false);
  assertTrue(loaded.getBoolean("supported"));assertEquals("title",loaded.getString("mode"));
  assertEquals(2,loaded.getJSONArray("stats").length());
  assertEquals("Kills",loaded.getJSONArray("stats").getJSONObject(0).getString("name"));
  assertEquals("3",loaded.getJSONArray("stats").getJSONObject(0).getString("current"));
  JSONObject result=stats.writeTitle(account,"8","Kills","12");
  assertEquals("Verified",result.getString("status"));assertEquals("12",result.getString("current"));
  assertEquals("12",result.getString("submitted"));
  assertEquals("4",patchVersion);
  assertEquals("https://statswrite.xboxlive.com/stats/users/123/scids/"+SCID8,patchUrl);
  assertEquals("http://stats.xboxlive.com/2017-1/schema#",patchBody.getString("$schema"));
  assertEquals(100,patchBody.getLong("previousRevision"));
  assertTrue(patchBody.getLong("revision")>100);
  assertEquals("12",patchBody.getJSONObject("stats").getJSONObject("title")
   .getJSONObject("Kills").getString("value"));
  try{stats.writeTitle(account,"8","NotAStat","1");fail("Undiscovered stat must not write");}
  catch(Exception expected){assertTrue(expected.getMessage().contains("cannot be edited"));}
 }

 @Test public void submittedValuesPersistMergeAndClearOnMatch()throws Exception{
  JSONObject store=new JSONObject();
  Stats.recordSubmitted(store,"123","7","AddGold.Value","42","Submitted, refresh to verify",1000);
  JSONObject row=new JSONObject().put("name","AddGold.Value").put("current",JSONObject.NULL);
  JSONObject loaded=new JSONObject().put("supported",true).put("stats",new JSONArray().put(row));
  // Xbox has not shown the value yet: the submitted value rides along.
  assertFalse(Stats.applyPending(store,"123","7",loaded));
  assertEquals("42",row.getString("submitted"));
  // Another account or title never sees it.
  JSONObject other=new JSONObject().put("name","AddGold.Value").put("current",JSONObject.NULL);
  JSONObject otherLoaded=new JSONObject().put("stats",new JSONArray().put(other));
  assertFalse(Stats.applyPending(store,"999","7",otherLoaded));
  assertFalse(other.has("submitted"));
  assertFalse(Stats.applyPending(store,"123","8",otherLoaded));
  assertFalse(other.has("submitted"));
  // Xbox shows a different value: current merges, submitted stays pending.
  row.put("current","5");row.remove("submitted");
  assertFalse(Stats.applyPending(store,"123","7",loaded));
  assertEquals("5",row.getString("current"));assertEquals("42",row.getString("submitted"));
  // Xbox shows the submitted value (other spelling): pending clears.
  row.put("current","42.0");row.remove("submitted");
  assertTrue(Stats.applyPending(store,"123","7",loaded));
  assertFalse(row.has("submitted"));
  String diagnostics=Stats.diagnosticsLines(store,"123");
  assertTrue(diagnostics.contains("Title 7"));
  assertTrue(diagnostics.contains("AddGold.Value = 42"));
  assertTrue(diagnostics.contains("Verified"));
  assertTrue(diagnostics.contains("1970-01-01T00:00:01Z"));
  assertFalse(diagnostics.contains("token"));
  assertEquals("",Stats.diagnosticsLines(store,"999"));
  // A later failed attempt is the diagnostics outcome, but the earlier
  // submitted value stays pending.
  Stats.recordSubmitted(store,"123","7","AddGold.Value","50","Submitted, refresh to verify",2000);
  Stats.recordFailed(store,"123","7","AddGold.Value","51","Failed: Xbox did not accept the request. Retry later.",3000);
  row.put("current",JSONObject.NULL);
  assertFalse(Stats.applyPending(store,"123","7",loaded));
  assertEquals("50",row.getString("submitted"));
  assertTrue(Stats.diagnosticsLines(store,"123").contains("= 51 · Failed:"));
  // A verified write records no pending value.
  Stats.recordSubmitted(store,"123","8","Kills","12","Verified",4000);
  JSONObject kills=new JSONObject().put("name","Kills").put("current","12");
  assertFalse(Stats.applyPending(store,"123","8",
   new JSONObject().put("stats",new JSONArray().put(kills))));
  assertFalse(kills.has("submitted"));
  assertTrue(Stats.valuesEqual("42","42.0"));
  assertTrue(Stats.valuesEqual("True","true"));
  assertFalse(Stats.valuesEqual("42","43"));
  assertFalse(Stats.valuesEqual("abc","abd"));
  assertFalse(Stats.valuesEqual(null,"42"));
 }

 @Test public void unsupportedCacheAndRollback()throws Exception{
  publish(2);Stats stats=stats();
  assertFalse(stats.load(account,"9",false).getBoolean("supported"));
  assertTrue(stats.load(account,"8",false).getBoolean("supported"));
  // Cached manifest and bundle keep working with no network.
  served.clear();Stats offline=stats();
  assertTrue(offline.load(account,"8",false).getBoolean("supported"));
  assertEquals(2,offline.revision);
  // A signed but older manifest is rejected in favour of the cached one.
  publish(1);offline.manifest(true);assertEquals(2,offline.revision);
  // A bundle that does not match the signed entry is rejected.
  JSONObject entry=new JSONObject().put("sha256","0".repeat(64)).put("size",3);
  try{Stats.parseBundle("8",entry,Core.utf("{}"));fail("Mismatched bundle must be rejected");}
  catch(Exception expected){assertTrue(expected.getMessage().contains("signed catalog"));}
 }
}
