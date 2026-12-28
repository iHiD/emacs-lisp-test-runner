;;; maze.el --- The functions of the maze world  -*- lexical-binding: t; -*-

(require 'interop)

(interop-define-call move "move" ())
(interop-define-call turn-left "turn_left" ())
(interop-define-call turn-right "turn_right" ())
(interop-define-call can-move-p "can_move" () boolean)
(interop-define-call can-turn-left-p "can_turn_left" () boolean)
(interop-define-call can-turn-right-p "can_turn_right" () boolean)

(provide 'maze)
