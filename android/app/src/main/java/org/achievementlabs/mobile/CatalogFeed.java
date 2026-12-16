package org.achievementlabs.mobile;
import org.json.*;
import java.math.BigInteger;
import java.io.ByteArrayOutputStream;
import java.security.*;
import java.security.spec.X509EncodedKeySpec;
import java.util.*;
import java.util.regex.*;
// Signed per-title event catalog (xannie12/mobile-catalog, mobile/v2). The app ships no event data:
// it verifies index.json against the catalog key, then downloads one title's recipes when that title is opened.
final class CatalogFeed {
 static final String ROOT="/mobile-catalog/mobile/v2/",BASE="https://xannie12.github.io"+ROOT,INDEX=BASE+"index.json",SIGNATURE=INDEX+".sig";
 // keys/catalog-signing-public.pem in the Gamerscore Labs catalog repository (ECDSA P-256, SubjectPublicKeyInfo).
 static final String PUBLIC_KEY="MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEpR/G8qR7tTcwvLTSvBIwYC4GFv2sTnvdwN2EfWq3clqh6VX5Fr1omRn1+AQZnXPSiLVDrExDnUPG6N7673tTwg==";
 static String publicKey=PUBLIC_KEY; // replaced only by unit tests, which sign with an ephemeral key
 static final int INDEX_LIMIT=8*1024*1024,SIGNATURE_LIMIT=1024,TITLE_LIMIT=4*1024*1024,MAX_TITLES=20000;
 static final Pattern PATH=Pattern.compile("titles/([0-9]{1,10})\\.([0-9a-f]{12})\\.json"),HEX=Pattern.compile("[0-9a-f]{64}");
 static boolean feedPath(String path){if(path.startsWith(ROOT)){String rest=path.substring(ROOT.length());return rest.equals("index.json")||rest.equals("index.json.sig")||PATH.matcher(rest).matches();}if(path.startsWith(Stats.ROOT)){String rest=path.substring(Stats.ROOT.length());return rest.equals("manifest.json")||rest.equals("manifest.json.sig")||PATH.matcher(rest).matches();}return false;}
 // The catalog signs with IEEE P1363 (32-byte r || 32-byte s), base64 with a trailing newline; Java verifies DER.
 static boolean verify(byte[] data,byte[] signature){
  try{byte[] raw=Base64.getDecoder().decode(new String(signature,java.nio.charset.StandardCharsets.US_ASCII).trim());if(raw.length!=64)return false;
   PublicKey key=KeyFactory.getInstance("EC").generatePublic(new X509EncodedKeySpec(Base64.getDecoder().decode(publicKey)));
   Signature s=Signature.getInstance("SHA256withECDSA");s.initVerify(key);s.update(data);return s.verify(der(raw));}
  catch(Exception e){return false;}
 }
 static byte[] der(byte[] raw){byte[] r=integer(Arrays.copyOfRange(raw,0,32)),s=integer(Arrays.copyOfRange(raw,32,64));ByteArrayOutputStream out=new ByteArrayOutputStream();out.write(0x30);out.write(r.length+s.length);out.write(r,0,r.length);out.write(s,0,s.length);return out.toByteArray();}
 static byte[] integer(byte[] value){byte[] v=new BigInteger(1,value).toByteArray();byte[] out=new byte[v.length+2];out[0]=0x02;out[1]=(byte)v.length;System.arraycopy(v,0,out,2,v.length);return out;}
 // Returns the verified index. minimumRevision rejects a rollback to an older signed catalog.
 static JSONObject index(byte[] data,byte[] signature,int minimumRevision)throws Exception{
  if(data.length>INDEX_LIMIT||signature.length>SIGNATURE_LIMIT)throw new Exception("Event catalog exceeds its size limit.");
  if(!verify(data,signature))throw new Exception("Event catalog signature is invalid. Existing event data retained.");
  JSONObject j=new JSONObject(Core.text(data));if(j.getInt("schema")!=1)throw new Exception("Unsupported event catalog. Update the app.");
  int revision=j.getInt("revision");if(revision<minimumRevision)throw new Exception("Event catalog is older than the installed one. Existing event data retained.");
  JSONObject titles=j.getJSONObject("titles");if(titles.length()>MAX_TITLES)throw new Exception("Event catalog limit exceeded.");
  for(Iterator<String> it=titles.keys();it.hasNext();){String id=it.next();if(!id.matches("[0-9]{1,10}"))throw new Exception("Invalid event catalog title.");JSONObject e=titles.getJSONObject(id);
   if(!e.isNull("reason")){if(e.getString("reason").isEmpty())throw new Exception("Invalid event catalog title.");continue;}
   Matcher m=PATH.matcher(e.getString("path"));String sha=e.getString("sha256");int size=e.getInt("size");
   if(!m.matches()||!m.group(1).equals(id)||!HEX.matcher(sha).matches()||!sha.startsWith(m.group(2))||size<1||size>TITLE_LIMIT||e.getInt("count")<1)throw new Exception("Invalid event catalog title.");}
  return j;
 }
 // Checks a downloaded (or cached) title file against its signed index entry, then renders every recipe once.
 static JSONObject title(String id,JSONObject entry,byte[] data,long now)throws Exception{
  if(data.length!=entry.getInt("size")||!Core.hash(data).equals(entry.getString("sha256")))throw new Exception("Event data does not match the signed catalog.");
  JSONObject t=new JSONObject(Core.text(data));if(!id.equals(t.getString("titleId")))throw new Exception("Event data is for a different title.");
  String template=t.getString("template");JSONObject recipes=t.getJSONObject("recipes").getJSONObject("recipes");
  if(template.length()>1024*1024||recipes.length()<1||recipes.length()>10000)throw new Exception("Event data limit exceeded.");
  for(Iterator<String> it=recipes.keys();it.hasNext();){String a=it.next();if(!a.matches("[0-9]{1,10}"))throw new Exception("Invalid achievement ID in event data.");JSONObject loops=t.getJSONObject("recipes").optJSONObject("loops");Core.payloads(template,recipes.getJSONArray(a),loops==null?1:loops.optInt(a,1),id,"0",now);}
  JSONObject out=new JSONObject().put("recipes",recipes);JSONObject loops=t.getJSONObject("recipes").optJSONObject("loops");if(loops!=null)out.put("loops",loops);return new JSONObject().put("template",template).put("recipes",out);
 }
}
