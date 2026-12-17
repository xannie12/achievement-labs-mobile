package org.achievementlabs.mobile;
import org.junit.*;import static org.junit.Assert.*;import org.json.*;import java.util.*;
public class GamerpicTests {
 static Map<String,String> settings(String... pairs){
  Map<String,String> map=new HashMap<>();
  for(int i=0;i<pairs.length;i+=2)map.put(pairs[i],pairs[i+1]);
  return map;
 }
 @Test public void copyDecisionPrefersTile()throws Exception{
  JSONObject found=Tools.copiedDecision("tag",settings(
   "Gamertag","Real Tag","Xbox360Gamerpic","584108cf0000123400001234\0",
   "PublicGamerpic","https://example.com/pic.png"));
  assertEquals("Real Tag",found.getString("gamertag"));
  assertEquals("tile",found.getString("kind"));
  assertEquals("584108cf0000123400001234",found.getString("tileKey"));
  assertEquals("https://assets.xboxgamer.pics/titles/584108cf/1234.png",found.getString("image"));
 }
 @Test public void copyDecisionFallsBackToPublicThenRaw()throws Exception{
  JSONObject pub=Tools.copiedDecision("tag",settings(
   "Xbox360Gamerpic","","PublicGamerpic","//example.com/pic.png",
   "GameDisplayPicRaw","https://example.com/raw.png"));
  assertEquals("public",pub.getString("kind"));
  assertEquals("https://example.com/pic.png",pub.getString("url"));
  JSONObject raw=Tools.copiedDecision("tag",settings(
   "PublicGamerpic","","GameDisplayPicRaw","https://example.com/raw.png"));
  assertEquals("https://example.com/raw.png",raw.getString("url"));
  assertEquals("tag",raw.getString("gamertag"));
 }
 @Test public void copyDecisionRejectsNoPicAndBadTile(){
  try{Tools.copiedDecision("tag",settings("Gamertag","tag"));fail();}
  catch(Exception e){assertEquals("No gamerpic found for that gamertag.",e.getMessage());}
  try{Tools.copiedDecision("tag",settings(
   "Xbox360Gamerpic","not-a-tile","PublicGamerpic","javascript:alert(1)"));fail();}
  catch(Exception e){assertEquals("No gamerpic found for that gamertag.",e.getMessage());}
 }
 @Test public void parseTileKeyShapes(){
  assertArrayEquals(new String[]{"584108cf","1234"},Tools.parseTileKey("584108cf0000123400001234\0"));
  assertArrayEquals(new String[]{"584108cf","0"},Tools.parseTileKey("584108cf0000000000000000"));
  assertNull(Tools.parseTileKey("584108cf0000123400009999"));
  assertNull(Tools.parseTileKey(""));
  assertNull(Tools.parseTileKey(null));
 }
}
