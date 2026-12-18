package org.achievementlabs.mobile;
import org.junit.*;import static org.junit.Assert.*;import org.json.*;
import java.io.File;import java.math.BigInteger;import java.nio.file.*;import java.security.*;import java.security.spec.ECGenParameterSpec;import java.util.*;
public class CatalogueTests {
 static final String TEMPLATE="{\"data\":{\"baseData\":{\"titleId\":\"7\",\"serviceConfigId\":\"00000000-0000-0000-0000-000000000001\",\"id\":REPLACEID}}}";
 KeyPair keys;File folder;Map<String,byte[]> served=new HashMap<>();List<String> fetched=new ArrayList<>();
 @Before public void keys()throws Exception{KeyPairGenerator g=KeyPairGenerator.getInstance("EC");g.initialize(new ECGenParameterSpec("secp256r1"));keys=g.generateKeyPair();CatalogFeed.publicKey=Base64.getEncoder().encodeToString(keys.getPublic().getEncoded());folder=Files.createTempDirectory("catalog").toFile();}
 @After public void restore(){CatalogFeed.publicKey=CatalogFeed.PUBLIC_KEY;}
 // Same format as the catalog's tools/sign.py: base64 of P1363 r || s, with a trailing newline.
 byte[] sign(byte[] data)throws Exception{Signature s=Signature.getInstance("SHA256withECDSA");s.initSign(keys.getPrivate());s.update(data);byte[] der=s.sign();int rl=der[3],sl=der[5+rl];byte[] raw=new byte[64];copy(der,4,rl,raw,0);copy(der,6+rl,sl,raw,32);return (Base64.getEncoder().encodeToString(raw)+"\n").getBytes("US-ASCII");}
 static void copy(byte[] der,int at,int length,byte[] raw,int to){byte[] v=new BigInteger(1,Arrays.copyOfRange(der,at,at+length)).toByteArray();int skip=v.length>32?v.length-32:0;System.arraycopy(v,skip,raw,to+32-(v.length-skip),v.length-skip);}
 static byte[] titleFile(String template)throws Exception{JSONObject recipes=new JSONObject().put("1",new JSONArray().put(new JSONArray().put(new JSONObject().put("target","REPLACEID").put("value","1"))));return Core.utf(new JSONObject().put("titleId","7").put("revision",3).put("template",template).put("recipes",new JSONObject().put("recipes",recipes)).toString()+"\n");}
 // Publishes a signed index listing title 7 (ready) and title 8 (blocked with a reason).
 void publish(int revision,byte[] title)throws Exception{String sha=Core.hash(title),path="titles/7."+sha.substring(0,12)+".json";
  JSONObject titles=new JSONObject().put("7",new JSONObject().put("name","Seven").put("classification","Supported").put("count",1).put("reason",JSONObject.NULL).put("revision",3).put("path",path).put("sha256",sha).put("size",title.length))
   .put("8",new JSONObject().put("name","Eight").put("classification","Testing").put("count",0).put("reason","Blocked on mobile."));
  byte[] index=Core.utf(new JSONObject().put("schema",1).put("revision",revision).put("generatedUtc","2026-12-08T00:00:00Z").put("titles",titles).toString());
  served.put(CatalogFeed.INDEX,index);served.put(CatalogFeed.SIGNATURE,sign(index));served.put(CatalogFeed.BASE+path,title);}
 Catalogue catalogue(){return new Catalogue(folder,(url,limit)->{fetched.add(url);byte[] b=served.get(url);if(b==null)throw new Exception("offline");if(b.length>limit)throw new Exception("too large");return b;});}

 @Test public void signedCatalogDownloadsTitlesOnDemandAndWorksOfflineFromCache()throws Exception{
  publish(2,titleFile(TEMPLATE));Catalogue c=catalogue();assertTrue(c.empty());
  assertTrue(c.unavailable("7").startsWith("Event data has not been downloaded yet"));
  assertEquals(1,c.sync());assertEquals(2,c.revision);assertEquals(Arrays.asList(CatalogFeed.INDEX,CatalogFeed.SIGNATURE),fetched);
  assertEquals("",c.unavailable("7"));assertFalse(c.payloads("7","1","0").isEmpty());assertEquals(3,fetched.size());
  assertTrue(c.mapped("7","1"));assertFalse(c.mapped("7","2"));assertEquals(3,fetched.size());
  assertEquals("Blocked on mobile.",c.unavailable("8"));assertEquals("No mobile event data is available for this title.",c.unavailable("9"));
  served.clear();Catalogue offline=catalogue();offline.load();assertEquals(2,offline.revision);assertFalse(offline.payloads("7","1","0").isEmpty());
 }
 @Test public void rejectsBadSignaturesRollbacksAndMismatchedTitles()throws Exception{
  publish(2,titleFile(TEMPLATE));Catalogue c=catalogue();c.sync();
  byte[] index=served.get(CatalogFeed.INDEX).clone();index[index.length-2]^=1;
  try{c.install(index,served.get(CatalogFeed.SIGNATURE));fail("A modified index must be rejected");}catch(Exception expected){assertTrue(expected.getMessage().contains("signature"));}
  publish(1,titleFile(TEMPLATE));
  try{c.sync();fail("An older revision must be rejected");}catch(Exception expected){assertTrue(expected.getMessage().contains("older"));}
  assertEquals(2,c.revision);
  publish(3,titleFile(TEMPLATE));c.sync();String path=c.index.getJSONObject("7").getString("path");byte[] wrong=titleFile(TEMPLATE.replace("\"7\"","\"7\" "));served.put(CatalogFeed.BASE+path,wrong);
  try{c.payloads("7","1","0");fail("A title file that differs from the signed index must be rejected");}catch(Exception expected){assertTrue(expected.getMessage().contains("signed catalog"));}
  // Append a byte to the cached index (flipping one could recreate another validly signed revision).
  Path cached=new File(folder,"index.json").toPath();Files.write(cached,(new String(Files.readAllBytes(cached),"UTF-8")+" ").getBytes("UTF-8"));Catalogue tampered=catalogue();try{tampered.load();fail("A modified cached index must not load");}catch(Exception expected){}
  assertTrue(tampered.empty());
 }
 @Test public void syncRemovesTitleFilesNoLongerListed()throws Exception{
  publish(2,titleFile(TEMPLATE));Catalogue c=catalogue();c.sync();c.payloads("7","1","0");String old=Catalogue.file(c.index.getJSONObject("7"));assertTrue(new File(folder,old).exists());
  publish(3,titleFile(TEMPLATE.replace("\"id\"","\"achievement\"")));c.sync();assertFalse(new File(folder,old).exists());assertFalse(c.payloads("7","1","0").isEmpty());
 }
 @Test public void offlinePacksNeverReplaceSignedTitlesAndRollbackInvalidIdentity()throws Exception{
  Catalogue c=catalogue();c.index=new JSONObject().put("99",new JSONObject().put("reason",JSONObject.NULL));
  JSONObject title=new JSONObject().put("template",TEMPLATE);
  title.put("recipes",new JSONObject().put("recipes",new JSONObject().put("1",new JSONArray().put(new JSONArray().put(new JSONObject().put("target","REPLACEID").put("value","1"))))));
  JSONObject feed=new JSONObject().put("schemaVersion",1).put("archiveSHA256","a".repeat(64)).put("generatedAt",java.time.Instant.now().toString()).put("titles",new JSONObject().put("7",title).put("99",title));
  assertEquals(1,c.merge(new JSONObject(feed.toString())));assertFalse(c.synced.has("99"));
  assertEquals(0,c.merge(feed));assertFalse(c.payloads("7","1","0").isEmpty());
  String before=c.synced.toString();feed.getJSONObject("titles").put("8",title);
  try{c.merge(feed);fail("Wrong game identity must reject the pack");}catch(Exception expected){}
  assertEquals(before,c.synced.toString());
 }
 @Test public void underConstructionFlagPresentAndAbsent()throws Exception{
  publish(2,titleFile(TEMPLATE));Catalogue c=catalogue();c.sync();
  assertFalse(c.underConstruction("7"));assertEquals(0,c.underConstructionTitles().length());
  c.index.getJSONObject("7").put("underConstruction",true);
  assertTrue(c.underConstruction("7"));assertEquals("7",c.underConstructionTitles().getString(0));
  assertFalse(c.payloads("7","1","0").isEmpty());
 }
}
