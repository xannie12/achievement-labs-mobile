package org.achievementlabs.mobile;
import org.junit.*;import static org.junit.Assert.*;import org.json.*;
public class SocialTests {
 @Test public void totalCountFieldVariants()throws Exception{
  assertEquals(400000,Tools.socialTotal(new JSONObject().put("totalCount",400000)));
  assertEquals(400000,Tools.socialTotal(new JSONObject().put("totalCount","400000")));
  assertEquals(87,Tools.socialTotal(new JSONObject().put("peopleCount",87)));
  assertEquals(-1,Tools.socialTotal(new JSONObject().put("people",new JSONArray())));
 }
 @Test public void personFilteringAndFields()throws Exception{
  JSONObject friend=new JSONObject().put("xuid","111").put("gamertag","Alpha")
   .put("displayPicRaw","https://example.com/a.png")
   .put("isFollowingCaller",true).put("isFollowedByCaller",true);
  assertEquals("Alpha",Tools.socialPerson(friend,"friends").getString("gamertag"));
  assertNull(Tools.socialPerson(friend,"following"));
  assertNotNull(Tools.socialPerson(friend,"followers"));
  JSONObject following=new JSONObject().put("xuid",222).put("modernGamertag","Beta")
   .put("isFollowingCaller",true).put("isFollowedByCaller",false);
  // numeric xuid is not a string in peoplehub; optString coerces it
  assertEquals("222",Tools.socialPerson(following,"following").getString("xuid"));
  assertNull(Tools.socialPerson(new JSONObject().put("xuid","nope"),"followers"));
 }

 @Test public void followCardFields()throws Exception{
  JSONObject root=new JSONObject().put("people",new JSONArray().put(new JSONObject()
   .put("gamertag","Alpha").put("gamerScore","12345")
   .put("displayPicRaw","https://example.com/a.png")
   .put("followerCount",400).put("followingCount",12).put("friendCount",3)
   .put("presenceDetail",new JSONObject().put("presenceText","Online"))));
  JSONObject card=Tools.followCard(root,"111","alpha",true);
  assertEquals("Alpha",card.getString("gamertag"));
  assertEquals(12345,card.getLong("gamerscore"));
  assertEquals(400,card.getLong("followers"));
  assertEquals(12,card.getLong("following"));
  assertEquals(3,card.getLong("friends"));
  assertEquals("Online",card.getString("presence"));
  assertTrue(card.getBoolean("isFollowing"));
  JSONObject bare=Tools.followCard(new JSONObject(),"222","Beta",false);
  assertEquals("Beta",bare.getString("gamertag"));
  assertFalse(bare.has("gamerscore"));
  assertFalse(bare.getBoolean("isFollowing"));
 }
 @Test public void followUrlShape(){
  assertEquals("https://social.xboxlive.com/users/xuid(1)/people/xuid(2)?app_name=xbox_on_windows&app_ctx=user_profile",
   Tools.followUrl("1","2"));
 }
}
