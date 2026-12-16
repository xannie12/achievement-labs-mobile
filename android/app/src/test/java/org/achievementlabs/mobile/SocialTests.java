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
}
