// Rexuiz DM stats: per-client match accumulators, JSON match report at
// intermission, HTTP push signed with the server's d0_blind_id key
// (crypto_uri_postbuf #513 + keyid) plus a JSON-lines fallback file.
// The private key never leaves the server. See DESIGN.md section 3.

// digest_hex = #639 (DP_QC_DIGEST_SHA256): digest_hex("SHA256", data)
string(string digest, string data, ...) digest_hex = #639;
// crypto_uri_postbuf = #513 (DP_QC_URI_POST): 6-arg form signs with keyid
// and sends X-D0-Blind-ID-Detached-Signature header. arg4 = raw postdata
// string, arg6 = key slot id (key_N.d0pk/key_N.d0si in basedir).
float(string url, float id, string content_type, string data, float buf, float keyid) crypto_uri_postbuf = #513;

.float dm_damage_dealt;
.float dm_damage_received;
.float dm_wep_kills[WEAPON_COUNT_EXTRA];
.float dm_wep_deaths[WEAPON_COUNT_EXTRA];
.float dm_wep_damage[WEAPON_COUNT_EXTRA];

float dmstats_enabled;
string dmstats_url;
string dmstats_key;
string dmstats_fallback_file;
string dmstats_match_id;
float dmstats_match_starttime;
float dmstats_start_wall;
float dmstats_uri_id;
string dmstats_pending_json;
string dmstats_pending_sig;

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
		print("dmstats: push failed, status ", ftos(status), " - saving to fallback\n");
		if (dmstats_pending_json != "")
			DMStats_FallbackSave(dmstats_pending_json);
	} else {
		print("dmstats: report accepted by ingest\n");
	}
	dmstats_pending_json = "";
}

void(string json) DMStats_FallbackSave {
	float fh = fopen(dmstats_fallback_file, FILE_APPEND);
	if (fh >= 0) {
		fputs(fh, json);
		fputs(fh, "\n");
		fclose(fh);
	} else {
		print("dmstats: cannot open fallback file ", dmstats_fallback_file, " - dumping to log\n");
		print("DMSTATS_JSON_BEGIN\n");
		print(json, "\n");
		print("DMSTATS_JSON_END\n");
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

// HMAC-SHA256(key, body) hex, implemented over digest_hex("SHA256", ...).
// QC has no native HMAC builtin, so we do the standard ipad/opad construction
// with the plain SHA256 digest.
string(string key, string body) DMStats_HMAC {
	string k = key;
	// keys longer than 64 bytes are hashed first
	if (strlen(k) > 64)
		k = digest_hex("SHA256", k);
	// pad/truncate to 64 bytes
	float i;
	string ipad = "", opad = "";
	for (i = 0; i < 64; i++) {
		float b = (i < strlen(k)) ? stoc(k, i) : 0;
		ipad = strcat(ipad, ctos(b ^ 0x36));
		opad = strcat(opad, ctos(b ^ 0x5c));
	}
	return digest_hex("SHA256", strcat(opad, digest_hex("SHA256", strcat(ipad, body))));
}

void(void) DMStats_Send {
	string json = DMStats_BuildReport();
	// Pure-QC transport: always write the JSONL fallback; the watcher
	// daemon POSTs it to the ingest API (adding the X-Signature header).
	// The uri_post push is attempted only when sv_dm_stats_http is 1.
	DMStats_FallbackSave(json);
	dmstats_pending_json = json;
	dmstats_pending_sig = DMStats_HMAC(dmstats_key, json);
	if (cvar("sv_dm_stats_http")) {
		// Native engine push: signed with the server's d0_blind_id key
		// (key slot sv_dm_stats_keyid, default 0) — the private key never
		// leaves the server; the ingest verifies the detached signature
		// against the registered public key fingerprint.
		float keyid = cvar("sv_dm_stats_keyid");
		float ok = crypto_uri_postbuf(dmstats_url, dmstats_uri_id, "application/json", json, -1, keyid);
		if (!ok)
			print("dmstats: crypto_uri_postbuf failed, fallback file has it\n");
		else
			print("dmstats: report queued via signed http (", ftos(strlen(json)), " bytes)\n");
	} else {
		print("dmstats: report saved to fallback (", ftos(strlen(json)), " bytes)\n");
	}
}

void(void) DMStats_MatchEnd {
	if (!cvar("sv_dm_stats"))
		return;
	dmstats_key = vm_cvar_string("sv_dm_stats_key");
	dmstats_match_id = strcat("m", ftos(floor(time * 1000)), "-", ftos(floor(random() * 1000000)));
	if (team_teams == 1)
		return; // not a DM variant; out of scope per design
	DMStats_Send();
}

void(void) DMStats_NewMatch {
	dmstats_match_id = strcat("m", ftos(floor(time * 1000)), "-", ftos(floor(random() * 1000000)));
	print("dmstats: new match id=", dmstats_match_id, " key=", dmstats_key, " enabled=", ftos(dmstats_enabled), "\n");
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
	dmstats_url = vm_cvar_string("sv_dm_stats_url");
	dmstats_key = vm_cvar_string("sv_dm_stats_key");
	dmstats_fallback_file = vm_cvar_string("sv_dm_stats_fallback_file");
	if (dmstats_fallback_file == "")
		dmstats_fallback_file = "dm_stats_pending.jsonl";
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
