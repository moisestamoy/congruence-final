import { create } from 'zustand';
import { persist } from 'zustand/middleware';
import { Task, TaskGroup, Note } from '../../types';
import { generateId } from '../../utils/id';

// La sección de Tareas ya no existe, pero el Diario comparte documento con ella
// (columna tasks_data en Supabase, clave congruence-tasks-v2 en localStorage).
// `tasks` y `groups` se conservan tal cual llegan y vuelven a salir intactos al
// guardar y sincronizar: nada los lee ni los modifica desde la interfaz.
interface DiaryState {
    tasks: Task[];
    groups: TaskGroup[];
    notes: Note[];
    soundEnabled: boolean;

    addNote: (title: string, content: string) => void;
    updateNote: (id: string, updates: Partial<Pick<Note, 'title' | 'content'>>) => void;
    removeNote: (id: string) => void;

    toggleSound: () => void;
}

export const useDiaryStore = create<DiaryState>()(
    persist(
        (set) => ({
            tasks: [],
            groups: [],
            notes: [],
            soundEnabled: true,

            addNote: (title, content) =>
                set((s) => ({
                    notes: [{
                        id: generateId(),
                        title,
                        content,
                        createdAt: Date.now(),
                        updatedAt: Date.now()
                    }, ...s.notes]
                })),

            updateNote: (id, updates) =>
                set((s) => ({
                    notes: s.notes.map(n => n.id === id ? { ...n, ...updates, updatedAt: Date.now() } : n)
                })),

            removeNote: (id) =>
                set((s) => ({ notes: s.notes.filter(n => n.id !== id) })),

            toggleSound: () =>
                set((s) => ({ soundEnabled: !s.soundEnabled })),
        }),
        {
            // Misma clave y versión de siempre: cambiarlas dispararía una migración
            // y se perderían las notas y las tareas guardadas en este dispositivo.
            name: 'congruence-tasks-v2',
            version: 2,
            migrate: (persisted) => persisted as DiaryState,
        }
    )
);
