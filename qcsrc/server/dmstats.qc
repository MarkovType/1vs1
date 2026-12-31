// Rexuiz DM stats: per-client match accumulators, JSON match report pushed at
// intermission via uri_post_signed (#802) — signed with the server's
// d0_blind_id key (X-D0-Blind-ID-Detached-Signature). No secret on the wire.
// See DESIGN.md section 3.

// digest_hex = #639 (DP_QC_DIGEST_SHA256): digest_hex("SHA256", data)
string(string digest, string data, ...) digest_hex = #639;
// uri_post_signed = #802: engine builtin added for DM stats — 1-arg form
// (stringbuffer); URL is read from cvar sv_dm_stats_url engine-side because
// gmqcc corrupts string arg0 in builtin calls. Signs the buffer body with
// d0_blind_id key sv_dm_stats_keyid -> X-D0-Blind-ID-Detached-Signature.
float() uri_post_signed = #802;

.float dm_damage_dealt;
.float dm_damage_received;
.float dm_wep_kills[WEAPON_COUNT_EXTRA];
.float dm_wep_deaths[WEAPON_COUNT_EXTRA];
.float dm_wep_damage[WEAPON_COUNT_EXTRA];

float dmstats_enabled;
string dmstats_match_id;
float dmstats_match_starttime;
float dmstats_start_wall;
float dmstats_uri_id;

var float(entity inflictor, entity attacker, float _damage, float deathtype, vector hitloc, vector force) dmstats_damage_handle_next;
var float(entity attacker, entity targ, float f) dmstats_score_give_frag_mod_next;

float(entity plr, float w) DMStats_WepKills { return plr.(dm_wep_kills[w]); }
float(entity plr, float w) DMStats_WepDeaths { return plr.(dm_wep_deaths[w]); }
float(entity plr, float w) DMStats_WepDamage { return plr.(dm_wep_damage[w]); }

float dmstats_last_deathtype;

var float(entity attacker, entity inflictor, float deathtype) dmstats_death_handle_next;
float(entity attacker, entity inflictor, float deathtype) DMStats_DeathHandle {
	dmstats_last_deathtype = deathtype;
	return dmstats_death_handle_next(attacker, inflictor, deathtype);
}

float(entity inflictor, entity attacker, float _damage, float deathtype, vector hitloc, vector force) DMStats_DamageHandle {
	if (attacker.classname == "player" && attacker != self && _damage > 0) {
		attacker.dm_damage_dealt += _damage;
		float w = DEATH_WEAPONOF(deathtype);
		if (w > 0)
			attacker.(dm_wep_damage[w]) += _damage;
	}
	if (self.classname == "player")
		self.dm_damage_received += _damage;
	return dmstats_damage_handle_next(inflictor, attacker, _damage, deathtype, hitloc, force);
}

float(entity attacker, entity targ, float f) DMStats_FragMod {
	if (!map_finished) {
		float w = DEATH_WEAPONOF(dmstats_last_deathtype);
		if (w > 0) {
			if (attacker.classname == "player" && f >= 0)
				attacker.(dm_wep_kills[w]) += 1;
			if (targ.classname == "player")
				targ.(dm_wep_deaths[w]) += 1;
		}
	}
	return dmstats_score_give_frag_mod_next(attacker, targ, f);
}

void(float id, float status, string data) DMStats_URI_Callback {
	if (status < 200 || status >= 300) {
		print("dmstats: push failed, status ", ftos(status), "\n");
	} else {
		print("dmstats: report accepted by ingest\n");
	}
}

string(float n) DMStats_F {
	if (n == floor(n))
		return ftos(n);
	return ftos(n);
}

string(entity plr, float w) DMStats_WeaponReport {
	entity wi = weapon_info(w);
	string name = "unknown";
	if (wi)
		name = wi.netname;
	float shots = plr.(bullets_fired[w]);
	float hits = plr.(bullets_hit[w]);
	if (shots <= 0 && hits <= 0 && DMStats_WepKills(plr, w) <= 0 && DMStats_WepDeaths(plr, w) <= 0 && DMStats_WepDamage(plr, w) <= 0)
		return "";
	string r = strcat("\"", name, "\": {\"shots\": ", DMStats_F(shots));
	r = strcat(r, ", \"hits\": ", DMStats_F(hits));
	r = strcat(r, ", \"kills\": ", DMStats_F(DMStats_WepKills(plr, w)));
	r = strcat(r, ", \"deaths\": ", DMStats_F(DMStats_WepDeaths(plr, w)));
	r = strcat(r, ", \"damage\": ", DMStats_F(DMStats_WepDamage(plr, w)), "}");
	return r;
}
string(entity plr) DMStats_PlayerReport {
	string json = "{\"nickname\": \"";
	json = strcat(json, plr.netname, "\"");
	json = strcat(json, ", \"client_id\": ", ftos(etof(plr)));
	json = strcat(json, ", \"ip\": \"", plr.netaddress, "\"");
	json = strcat(json, ", \"team\": ", ftos(plr.team));
	float score = 0, kills = 0, deaths = 0, suicides = 0;
	if (plr.scorekeeper) {
		score = plr.scorekeeper.scores[SP_SCORE];
		kills = plr.scorekeeper.scores[SP_KILLS];
		deaths = plr.scorekeeper.scores[SP_DEATHS];
		suicides = plr.scorekeeper.scores[SP_SUICIDES];
	}
	json = strcat(json, ", \"score\": ", DMStats_F(score));
	json = strcat(json, ", \"frags\": ", DMStats_F(kills));
	json = strcat(json, ", \"deaths\": ", DMStats_F(deaths));
	json = strcat(json, ", \"suicides\": ", DMStats_F(suicides));
	json = strcat(json, ", \"teamkills\": 0");
	json = strcat(json, ", \"damage_dealt\": ", DMStats_F(plr.dm_damage_dealt));
	json = strcat(json, ", \"damage_received\": ", DMStats_F(plr.dm_damage_received));
	json = strcat(json, ", \"playtime\": ", DMStats_F(plr.play_time));
	json = strcat(json, ", \"winner\": ", (plr == score_winning_condition_helper_winner) ? "true" : "false");
	json = strcat(json, ", \"bot\": ", (clienttype(plr) == VM_CLIENTTYPE_BOT) ? "true" : "false");
	json = strcat(json, ", \"weapons\": {");
	float w;
	float first = 1;
	for (w = WEAPON_FIRST; w < WEAPON_COUNT_EXTRA; w++) {
		string wr = DMStats_WeaponReport(plr, w);
		if (wr != "") {
			if (!first)
				json = strcat(json, ", ");
			json = strcat(json, wr);
			first = 0;
		}
	}
	json = strcat(json, "}}");
	return json;
}

string(void) DMStats_BuildReport {
	// Note: no "key" field — auth is via X-D0-Blind-ID-Detached-Signature.
	string json = strcat("{\"schema_version\": 1, \"match_id\": \"", dmstats_match_id, "\"");
	json = strcat(json, ", \"server\": {\"name\": \"", vm_cvar_string("hostname"), "\"");
	json = strcat(json, ", \"ip\": \"\"}");
	json = strcat(json, ", \"gametype\": \"", game_type_name(game_type), "\"");
	json = strcat(json, ", \"profile\": \"", vm_cvar_string("g_profile"), "\"");
	json = strcat(json, ", \"map\": \"", mapname, "\"");
	json = strcat(json, ", \"timelimit\": ", DMStats_F(cvar("timelimit")));
	json = strcat(json, ", \"fraglimit\": ", DMStats_F(cvar("fraglimit")));
	json = strcat(json, ", \"started_at\": \"", strftime(0, "%Y-%m-%dT%H:%M:%SZ", gettime(1)), "\"");
	json = strcat(json, ", \"duration\": ", DMStats_F(time - dmstats_match_starttime));
	json = strcat(json, ", \"send_ip\": ", (cvar("sv_dm_stats_send_ip") ? "true" : "false"));
	json = strcat(json, ", \"players\": [");
	entity e;
	float first = 1;
	CLIENT_FOR_EACH(e) {
		if (e.classname != "player")
			continue;
		if (!first)
			json = strcat(json, ", ");
		json = strcat(json, DMStats_PlayerReport(e));
		first = 0;
	}
	json = strcat(json, "], \"kill_feed\": []}");
	return json;
}

void(void) DMStats_Send {
	string json = DMStats_BuildReport();
	// Read cvars lazily at send time: server.cfg is exec'd after world_init,
	// so reading them in DMStats_Init would see the defaults.
	string url = vm_cvar_string("sv_dm_stats_url");
	if (url == "") {
		print("dmstats: sv_dm_stats_url empty, not sending\n");
		return;
	}
	vm_cvar_set("sv_dm_stats_uri_id", ftos(dmstats_uri_id));
	vm_cvar_set("sv_dm_stats_url", url);
	// #802 takes 0 args — gmqcc corrupts args in builtin calls, so everything
	// is passed via cvars: body via a string buffer referenced by sv_dm_stats_buf.
	float buf = vm_buf_create();
	vm_bufstr_set(buf, 0, json);
	vm_cvar_set("sv_dm_stats_buf", ftos(buf));
	float ok = uri_post_signed();
	vm_buf_del(buf);
	if (!ok)
		print("dmstats: uri_post_signed rejected locally\n");
	else
		print("dmstats: report queued via signed http (", ftos(strlen(json)), " bytes)\n");
}

void(void) DMStats_MatchEnd {
	if (!cvar("sv_dm_stats"))
		return;
	dmstats_match_id = strcat("m", ftos(floor(time * 1000)), "-", ftos(floor(random() * 1000000)));
	if (team_teams == 1)
		return; // not a DM variant; out of scope per design
	DMStats_Send();
}

void(void) DMStats_NewMatch {
	dmstats_match_id = strcat("m", ftos(floor(time * 1000)), "-", ftos(floor(random() * 1000000)));
	print("dmstats: new match id=", dmstats_match_id, " enabled=", ftos(dmstats_enabled), "\n");
	dmstats_match_starttime = time; dmstats_start_wall = gettime(1);
	entity e;
	CLIENT_FOR_EACH_REAL(e) {
		if (e.classname != "player")
			continue;
		e.dm_damage_dealt = 0;
		e.dm_damage_received = 0;
		float w;
		for (w = WEAPON_FIRST; w < WEAPON_COUNT_EXTRA; w++) {
			e.(dm_wep_kills[w]) = 0;
			e.(dm_wep_deaths[w]) = 0;
			e.(dm_wep_damage[w]) = 0;
		}
	}
}

void(void) DMStats_Init {
	dmstats_enabled = cvar("sv_dm_stats");
	if (!dmstats_enabled)
		return;
	dmstats_uri_id = uri_register_handler(DMStats_URI_Callback);
	dmstats_death_handle_next = plugin_player_death_handle;
	plugin_player_death_handle = DMStats_DeathHandle;
	dmstats_damage_handle_next = plugin_chain_player_damage_handle;
	plugin_chain_player_damage_handle = DMStats_DamageHandle;
	dmstats_score_give_frag_mod_next = plugin_chain_score_give_frag_mod;
	plugin_chain_score_give_frag_mod = DMStats_FragMod;
}
