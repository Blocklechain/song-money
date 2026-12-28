/* song.money — Emblade catalogue player. Vanilla, no deps.
   Streams each track from /songs/<id>/audio.ogg (same origin as this page). */
(function () {
  "use strict";
  var ASSET_BASE = ""; // same-origin; audio at /songs/<id>/audio.ogg
  var tracks = [];
  var filtered = [];
  var current = -1;

  var $ = function (id) { return document.getElementById(id); };
  var listEl = $("tracklist"), emptyEl = $("empty"), searchEl = $("search");
  var playerEl = $("player"), audio = $("audio");
  var ppEl = $("pp"), pTitle = $("p-title"), seekEl = $("seek");
  var tCur = $("t-cur"), tDur = $("t-dur");

  function audioUrl(id) { return ASSET_BASE + "/songs/" + encodeURIComponent(id) + "/audio.ogg"; }
  function fmt(s) {
    if (!isFinite(s) || s < 0) s = 0;
    var m = Math.floor(s / 60), r = Math.floor(s % 60);
    return m + ":" + (r < 10 ? "0" : "") + r;
  }

  function render(rows) {
    listEl.textContent = "";
    var frag = document.createDocumentFragment();
    rows.forEach(function (t) {
      var li = document.createElement("li");
      li.className = "track" + (t.id === (tracks[current] && tracks[current].id) ? " is-playing" : "");
      li.setAttribute("data-id", t.id);
      li.innerHTML =
        '<button class="track-play" type="button" aria-label="Play">▶</button>' +
        '<span class="track-title"></span>' +
        '<span class="track-idx"></span>';
      li.querySelector(".track-title").textContent = t.title;
      li.querySelector(".track-idx").textContent = t._n;
      li.addEventListener("click", function () { playById(t.id); });
      frag.appendChild(li);
    });
    listEl.appendChild(frag);
    emptyEl.hidden = rows.length !== 0;
  }

  function indexOfId(id) {
    for (var i = 0; i < tracks.length; i++) if (tracks[i].id === id) return i;
    return -1;
  }

  function playById(id) { playIndex(indexOfId(id)); }

  function playIndex(i) {
    if (i < 0 || i >= tracks.length) return;
    current = i;
    var t = tracks[i];
    audio.src = audioUrl(t.id);
    audio.play().catch(function () {});
    pTitle.textContent = t.title;
    playerEl.hidden = false;
    markPlaying();
  }

  function markPlaying() {
    var id = tracks[current] && tracks[current].id;
    var rows = listEl.querySelectorAll(".track");
    for (var i = 0; i < rows.length; i++) {
      var on = rows[i].getAttribute("data-id") === id;
      rows[i].classList.toggle("is-playing", on);
      rows[i].querySelector(".track-play").textContent = on && !audio.paused ? "॥" : "▶";
    }
    ppEl.textContent = audio.paused ? "▶" : "॥";
  }

  function next() { if (current >= 0) playIndex((current + 1) % tracks.length); }

  // --- player controls ---
  ppEl.addEventListener("click", function () {
    if (audio.paused) audio.play().catch(function () {}); else audio.pause();
  });
  $("p-close").addEventListener("click", function () {
    audio.pause(); playerEl.hidden = true; current = -1; markPlaying();
  });
  audio.addEventListener("play", markPlaying);
  audio.addEventListener("pause", markPlaying);
  audio.addEventListener("ended", next);
  audio.addEventListener("timeupdate", function () {
    if (audio.duration) seekEl.value = String(Math.round((audio.currentTime / audio.duration) * 1000));
    tCur.textContent = fmt(audio.currentTime);
  });
  audio.addEventListener("loadedmetadata", function () { tDur.textContent = fmt(audio.duration); });
  seekEl.addEventListener("input", function () {
    if (audio.duration) audio.currentTime = (seekEl.value / 1000) * audio.duration;
  });

  $("play-all").addEventListener("click", function () { if (tracks.length) playIndex(0); });

  // --- search ---
  searchEl.addEventListener("input", function () {
    var q = searchEl.value.trim().toLowerCase();
    filtered = q ? tracks.filter(function (t) { return t.title.toLowerCase().indexOf(q) !== -1; }) : tracks;
    render(filtered);
  });

  // --- load catalogue ---
  fetch("/catalog.json", { cache: "no-cache" })
    .then(function (r) { return r.json(); })
    .then(function (data) {
      tracks = (data || []).map(function (t, i) { return { id: t.id, title: t.title, _n: i + 1 }; });
      filtered = tracks;
      $("song-count").textContent = String(tracks.length);
      render(tracks);
    })
    .catch(function () {
      $("song-count").textContent = "—";
      emptyEl.hidden = false;
      emptyEl.textContent = "Catalogue unavailable right now.";
    });
})();
