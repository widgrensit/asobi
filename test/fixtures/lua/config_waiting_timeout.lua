-- A match that waits two minutes for backfill instead of the default one.
match_size      = 2
max_players     = 8
min_players     = 4
waiting_timeout = 120000

function init(config) return {} end
function join(player_id, state) return state end
function leave(player_id, state) return state end
function handle_input(player_id, input, state) return state end
function tick(state) return state end
function get_state(player_id, state) return state end
